import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';
import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

final class Module extends SchemaModule {
  Module(this.source, {this.declarations, this.steps = const []});
  final SchemaModule source;
  final List<SchemaTable>? declarations;
  final List<SchemaMigration> steps;
  @override
  String get key => source.key;
  @override
  List<String> get dependencies => source.dependencies;
  @override
  Set<String> get prefixes => source.prefixes;
  @override
  List<SchemaSeed> get seeds => source.seeds;
  @override
  List<SchemaTable> get tables => declarations ?? source.tables;
  @override
  List<SchemaMigration> get migrations => steps;
}

SchemaTable legacyRegistry() => SchemaTable(
  name: 'ext_field_def',
  tenant: true,
  columns: [
    const SchemaColumn('id', StorageType.text),
    const SchemaColumn('created_at', StorageType.int64),
    const SchemaColumn('org_id', StorageType.text),
    const SchemaColumn('entity', StorageType.text),
    const SchemaColumn('owner', StorageType.text),
    const SchemaColumn('field_key', StorageType.text),
    const SchemaColumn('value_type', StorageType.text),
    const SchemaColumn('indexed', StorageType.boolean),
    const SchemaColumn('required', StorageType.boolean),
    const SchemaColumn('label_i18n', StorageType.text),
  ],
  references: [
    SchemaReference(
      table: 'core_organization',
      columns: ['org_id'],
      targetColumns: ['id'],
    ),
  ],
  indexes: [
    SchemaIndex('ext_field_def_org_id_entity_owner_field_key_idx', [
      'org_id',
      'entity',
      'owner',
      'field_key',
    ], unique: true),
  ],
);

List<SchemaModule> oldModules() => [
  for (final m in h.modules())
    if (m.key == 'ext')
      Module(
        m,
        declarations: [
          legacyRegistry(),
          ...m.tables.where((t) => t.name != 'ext_field_def'),
        ],
      )
    else if (m.key == 'sys')
      Module(
        m,
        declarations: m.tables
            .where((t) => ['sys_audit_record', 'lic_state'].contains(t.name))
            .toList(),
      )
    else
      m,
];

void main() {
  for (final postgres in [false, true]) {
    group(postgres ? 'ext migration PG' : 'ext migration SQLite', () {
      late h.Fixture fixture;
      final index = ExtIndex(
        entity: 'party_party',
        owner: 'plg_demo',
        fieldKey: 'amount',
        type: ExtValueType.money,
      );
      List<SchemaModule> upgraded() => [
        for (final m in h.modules())
          if (m.key == 'core')
            Module(
              const ExtIndexGenerator().apply(m, [index]),
              steps: [
                SchemaMigration(
                  schemaVersion: 2,
                  moduleVersion: 1,
                  changes: [CreateExtIndex(index)],
                ),
              ],
            )
          else if (m.key == 'ext')
            Module(
              m,
              steps: [
                SchemaMigration(
                  schemaVersion: 2,
                  moduleVersion: 1,
                  changes: [const UpgradeExtRegistry()],
                ),
              ],
            )
          else if (m.key == 'sys')
            Module(
              m,
              steps: [
                SchemaMigration(
                  schemaVersion: 2,
                  moduleVersion: 1,
                  changes: [
                    for (final t in settingTables) CreateTable(t),
                    CreateTable(projectionStateTable),
                  ],
                ),
              ],
            )
          else
            m,
      ];
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
      });
      tearDown(() => fixture.close());
      test(
        'upgrade preserves ext values, dependent business rows and constraints',
        () async {
          final db = await fixture.open(schema: oldModules());
          final access = db.forOrganization(h.orgA);
          await access.parties.create(
            id: h.id(80),
            kind: 'company',
            name: 'Party',
            createdAtEpoch: 0,
            extension: {
              'plg_demo': {'amount': 123},
            },
          );
          final document = await access.documents.createDraft(
            id: h.id(81),
            number: '1',
            date: BusinessDate.ofUtc(DateTime.utc(2026, 9, 26)),
            currency: 'RUB',
            totalMinor: 123,
            totalTaxMinor: 0,
            createdAtEpoch: 0,
            partyId: h.id(80),
          );
          expect(document.isOk, isTrue);
          final next = await fixture.open(schema: upgraded(), version: 2);
          expect(
            (await next.forOrganization(h.orgA).parties.get(h.id(80)))
                .valueOrNull!
                .extension,
            {
              'plg_demo': {'amount': 123},
            },
          );
          expect(
            (await next.forOrganization(h.orgA).documents.get(h.id(81)))
                .valueOrNull!
                .partyId,
            h.id(80),
          );
          final registry = next.extFields(clock: TestClock(), ids: TestIds());
          await registry.declare(
            ExtFieldDefinition(
              entity: 'party_party',
              owner: 'plg_demo',
              fieldKey: 'amount',
              type: ExtValueType.money,
              indexed: true,
              labels: {'ru': 'Сумма'},
            ),
          );
          expect(
            await next
                .extFields(clock: TestClock(), ids: TestIds(), orgId: h.orgA)
                .matching(
                  entity: 'party_party',
                  owner: 'plg_demo',
                  fieldKey: 'amount',
                  value: 123,
                  date: DateTime.utc(2026, 9, 26),
                  pagination: Pagination(),
                ),
            [h.id(80).toString()],
          );
          await next
              .settings(
                definitions: [
                  SettingDefinition(
                    key: 'enabled',
                    type: SettingType.boolean,
                    defaultValue: false,
                  ),
                ],
                clock: TestClock(),
                ids: TestIds(),
                orgId: h.orgA,
              )
              .set('enabled', true);
          if (!postgres) {
            expect(
              await fixture.raw('PRAGMA foreign_key_check', null),
              isEmpty,
            );
            expect(
              (await fixture.raw(
                'PRAGMA foreign_keys',
                null,
              )).single['foreign_keys'],
              1,
            );
          }
        },
      );
      test(
        'legacy backfill requires policy; upgrade rolls back',
        () async {
          await fixture.open(schema: oldModules());
          await fixture.raw(
            'INSERT INTO ext_field_def '
            '(id,created_at,org_id,entity,owner,field_key,'
            'value_type,indexed,required,label_i18n) '
            "VALUES ('legacy',0,'${h.orgA.value}','party_party', "
            "'user','field','text',false,false,'{}')",
            null,
          );
          await expectLater(
            fixture.open(schema: upgraded(), version: 2),
            throwsStateError,
          );
          expect(
            (await fixture.raw(
              'SELECT id FROM ext_field_def',
              null,
            )).single['id'],
            'legacy',
          );
          final columnCheck = postgres
              ? 'SELECT column_name AS name FROM information_schema.columns '
                    "WHERE table_name='party_party'"
              : 'PRAGMA table_xinfo(party_party)';
          expect(
            (await fixture.raw(
              columnCheck,
              null,
            )).any((r) => r['name'] == index.columnName),
            false,
          );
        },
      );
    });
  }
}

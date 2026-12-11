import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import '../support/harness.dart';

void main() {
  for (final entry in {
    'sqlite': Fixture.sqlite,
    'postgres': Fixture.postgres,
  }.entries) {
    group('data parity [${entry.key}]', () {
      late Fixture fixture;
      late AxiomaDatabase db;
      setUp(() async {
        fixture = await entry.value();
        db = await fixture.open();
      });
      tearDown(() => fixture.close());
      test(
        'composed schema, typed int64/boolean/JSON and org isolation',
        () async {
          final a = db.forOrganization(orgA);
          final b = db.forOrganization(orgB);
          final party = await a.parties.create(
            id: id(10),
            kind: 'organization',
            name: 'Ёж',
            createdAtEpoch: 1780000000123,
            extension: {'ru': 'Привет', 'flag': true},
          );
          expect(party, isA<Ok<PartyRecord>>());
          expect(party.valueOrNull!.isActive, isTrue);
          expect((await b.parties.get(id(10))).valueOrNull, isNull);
          expect((await a.parties.list(Pagination())).valueOrNull!.length, 1);
          expect((await b.parties.list(Pagination())).valueOrNull, isEmpty);
          final doc = await a.documents.createDraft(
            id: id(20),
            number: '0001',
            date: BusinessDate.parse('2026-09-26'),
            currency: 'RUB',
            totalMinor: 9000000000000001,
            totalTaxMinor: 0,
            createdAtEpoch: 1780000000123,
            partyId: id(10),
          );
          expect(doc, isA<Ok<DocumentRecord>>());
          final read = (await a.documents.get(id(20))).valueOrNull!;
          expect(read.totalMinor, 9000000000000001);
          expect(read.date.toString(), '2026-09-26');
          expect((await b.documents.get(id(20))).valueOrNull, isNull);
          final foreign = await b.documents.createDraft(
            id: id(21),
            number: '2',
            date: BusinessDate.parse('2026-09-26'),
            currency: 'RUB',
            totalMinor: 1,
            totalTaxMinor: 0,
            createdAtEpoch: 0,
            partyId: id(10),
          );
          expect(foreign.failureOrNull, isA<PermissionFailure>());
          expect((await b.documents.list(Pagination())).valueOrNull, isEmpty);
        },
      );
      test('transaction rollback and deterministic Pagination', () async {
        final a = db.forOrganization(orgA);
        await expectLater(
          a.transaction(() async {
            await a.parties.create(
              id: id(12),
              kind: 'person',
              name: 'rollback',
              createdAtEpoch: 0,
            );
            throw StateError('rollback');
          }),
          throwsStateError,
        );
        expect((await a.parties.get(id(12))).valueOrNull, isNull);
        for (final n in [15, 14, 13]) {
          expect(
            (await a.parties.create(
              id: id(n),
              kind: 'person',
              name: 'same',
              createdAtEpoch: 0,
            )).isOk,
            isTrue,
          );
        }
        final page = (await a.parties.list(
          Pagination(limit: 1, offset: 1),
        )).valueOrNull!;
        expect(page.single.id, id(14));
      });
      test(
        'constraints protect org references and append-only audit',
        () async {
          final a = db.forOrganization(orgA);
          expect(
            (await a.parties.create(
              id: id(30),
              kind: 'person',
              name: 'A',
              createdAtEpoch: 0,
            )).isOk,
            isTrue,
          );
          expect(
            (await a.documents.createDraft(
              id: id(31),
              number: 'A',
              date: BusinessDate.parse('2026-09-26'),
              currency: 'RUB',
              totalMinor: 1,
              totalTaxMinor: 0,
              createdAtEpoch: 0,
              partyId: id(30),
            )).isOk,
            isTrue,
          );
          await expectLater(
            fixture.raw(
              'UPDATE doc_document'
              " SET org_id = '${orgB.value}'"
              " WHERE id = '${id(31)}'",
              null,
            ),
            throwsA(anything),
          );
          await fixture.raw(
            'INSERT INTO sys_audit_record'
            ' (id, created_at'
            ' , org_id'
            ' , actor_kind, actor_id, action, object_type'
            ' , object_id, correlation_id)'
            " VALUES ('${id(32)}', 0, '${orgA.value}'"
            " , 'system', 'test'"
            " , 'create', 'party', '${id(30)}'"
            " , 'test')",
            orgA,
          );
          await expectLater(
            fixture.raw(
              'UPDATE sys_audit_record'
              " SET action = 'changed'"
              " WHERE id = '${id(32)}'",
              orgA,
            ),
            throwsA(anything),
          );
          await expectLater(
            fixture.raw(
              "DELETE FROM sys_audit_record WHERE id = '${id(32)}'",
              orgA,
            ),
            throwsA(anything),
          );
          if (entry.key == 'postgres') {
            expect(
              await fixture.raw('SELECT * FROM party_party', orgB),
              isEmpty,
            );
            await expectLater(
              fixture.raw(
                'UPDATE party_party'
                " SET org_id = '${orgB.value}'"
                " WHERE id = '${id(30)}'",
                orgA,
              ),
              throwsA(anything),
            );
          }
          // Database exceptions become Result failures after rollback.
          final duplicate = await a.documents.createDraft(
            id: id(31),
            number: 'duplicate',
            date: BusinessDate.parse('2026-09-26'),
            currency: 'RUB',
            totalMinor: 1,
            totalTaxMinor: 0,
            createdAtEpoch: 0,
          );
          expect(duplicate.failureOrNull, isA<InfraFailure>());
          expect((await a.documents.get(id(31))).valueOrNull!.number, 'A');
        },
      );
      test(
        'core upgrades preserve rows, failed DDL rolls back, downgrade rejects',
        () async {
          await fixture.close();
          fixture = await entry.value();
          db = await fixture.open(schema: modules(extra: [UpgradeModule(1)]));
          await fixture.raw(
            'INSERT INTO sample_data'
            ' (id, name)'
            " VALUES ('one'"
            " , 'same'), ('two', 'same')",
            null,
          );
          await expectLater(
            fixture.open(
              schema: modules(extra: [UpgradeModule(2, failing: true)]),
              version: 2,
            ),
            throwsA(anything),
          );
          db = await fixture.open(schema: modules(extra: [UpgradeModule(1)]));
          expect(
            await fixture.raw('SELECT * FROM sample_data', null),
            hasLength(2),
          );
          expect(
            (await fixture.raw(
              'SELECT * FROM sample_data',
              null,
            )).first.containsKey('extra'),
            isFalse,
          );
          db = await fixture.open(
            schema: modules(extra: [UpgradeModule(2)]),
            version: 2,
          );
          expect(
            (await fixture.raw(
              'SELECT * FROM sample_data',
              null,
            )).map((r) => r['extra']),
            everyElement(7),
          );
          await expectLater(
            fixture.open(schema: modules(extra: [UpgradeModule(1)])),
            throwsA(anything),
          );
          db = await fixture.open(
            schema: modules(extra: [UpgradeModule(2)]),
            version: 2,
          );
        },
      );
      test(
        'plugin FK and overlapping namespaces fail before any DDL',
        () async {
          final migrator = db.pluginMigrator(
            clock: FixedClock(DateTime.utc(2026)),
            newId: () => id(50),
          );
          await expectLater(
            migrator.apply('plg_demo', [
              PluginSchemaMigration(
                version: 1,
                hash: 'a' * 64,
                changes: [
                  CreateTable(
                    SchemaTable(
                      name: 'plg_demo_unsafe',
                      tenant: true,
                      columns: [
                        const SchemaColumn('id', StorageType.text),
                        const SchemaColumn('org_id', StorageType.text),
                        const SchemaColumn('party_id', StorageType.text),
                      ],
                      references: [
                        SchemaReference(
                          table: 'core_organization',
                          columns: ['org_id'],
                          targetColumns: ['id'],
                        ),
                        SchemaReference(
                          table: 'party_party',
                          columns: ['party_id'],
                          targetColumns: ['id'],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ]),
            throwsStateError,
          );
          await fixture.raw(
            'INSERT INTO ext_plugin'
            ' (id, created_at, plugin_key, version'
            ' , min_sdk_version'
            ' , manifest, status)'
            " VALUES ('${id(51)}', 0, 'plg_demo_child', '1', '1', '{}'"
            " , 'enabled')",
            null,
          );
          await expectLater(
            migrator.apply('plg_demo', [
              PluginSchemaMigration(
                version: 1,
                hash: 'a' * 64,
                changes: [
                  CreateTable(
                    SchemaTable(
                      name: 'plg_demo_child_items',
                      tenant: true,
                      references: [
                        SchemaReference(
                          table: 'core_organization',
                          columns: ['org_id'],
                          targetColumns: ['id'],
                        ),
                      ],
                      columns: [
                        const SchemaColumn('id', StorageType.text),
                        const SchemaColumn('org_id', StorageType.text),
                      ],
                    ),
                  ),
                ],
              ),
            ]),
            throwsStateError,
          );
          expect(
            await fixture.raw('SELECT * FROM ext_plugin_schema_version', null),
            isEmpty,
          );
        },
      );
      test(
        'plugin references include columns from earlier revisions',
        () async {
          var next = 60;
          final migrator = db.pluginMigrator(
            clock: FixedClock(DateTime.utc(2026)),
            newId: () => id(next++),
          );
          final orgReference = SchemaReference(
            table: 'core_organization',
            columns: ['org_id'],
            targetColumns: ['id'],
          );
          final steps = [
            PluginSchemaMigration(
              version: 1,
              hash: 'a' * 64,
              changes: [
                CreateTable(
                  SchemaTable(
                    name: 'plg_demo_parent',
                    tenant: true,
                    columns: [
                      const SchemaColumn('id', StorageType.text),
                      const SchemaColumn('org_id', StorageType.text),
                    ],
                    references: [orgReference],
                  ),
                ),
              ],
            ),
            PluginSchemaMigration(
              version: 2,
              hash: 'b' * 64,
              changes: [
                const AddColumn(
                  'plg_demo_parent',
                  SchemaColumn('code', StorageType.text, nullable: true),
                ),
                CreateIndex(
                  'plg_demo_parent',
                  SchemaIndex('plg_demo_parent_code_idx', [
                    'org_id',
                    'code',
                  ], unique: true),
                ),
              ],
            ),
            PluginSchemaMigration(
              version: 3,
              hash: 'c' * 64,
              changes: [
                CreateTable(
                  SchemaTable(
                    name: 'plg_demo_child',
                    tenant: true,
                    columns: [
                      const SchemaColumn('id', StorageType.text),
                      const SchemaColumn('org_id', StorageType.text),
                      const SchemaColumn('parent_code', StorageType.text),
                    ],
                    references: [
                      orgReference,
                      SchemaReference(
                        table: 'plg_demo_parent',
                        columns: ['org_id', 'parent_code'],
                        targetColumns: ['org_id', 'code'],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ];
          expect((await migrator.apply('plg_demo', steps)).isOk, isTrue);
          expect((await migrator.apply('plg_demo', steps)).isOk, isTrue);
          await fixture.raw(
            'INSERT INTO plg_demo_parent (id, org_id, code) '
            "VALUES ('${id(70)}', '${orgA.value}', 'x')",
            null,
          );
          await expectLater(
            fixture.raw(
              'INSERT INTO plg_demo_child '
              '(id, org_id, parent_code) '
              "VALUES ('${id(71)}', '${orgB.value}', 'x')",
              orgB,
            ),
            throwsA(anything),
          );
          if (entry.key == 'postgres') {
            expect(
              await fixture.raw('SELECT * FROM plg_demo_parent', orgB),
              isEmpty,
            );
          }
        },
      );

      test(
        'application PG profile opens deployed schema without DDL',
        () async {
          if (fixture.connection case final PostgresConnection c) {
            await db.close();
            db = await AxiomaDatabase.compose(
              connection: PostgresConnection(
                host: c.host,
                port: c.port,
                database: c.database,
                username: c.username,
                password: c.password,
                requireTls: false,
                runtimeRole: c.runtimeRole,
              ),
              modules: modules(),
            );
            expect(
              (await db.forOrganization(orgA).parties.list(Pagination())).isOk,
              isTrue,
            );
            await db.close();
            await expectLater(
              AxiomaDatabase.compose(
                connection: PostgresConnection(
                  host: c.host,
                  port: c.port,
                  database: c.database,
                  username: c.username,
                  password: c.password,
                  requireTls: false,
                  runtimeRole: c.runtimeRole,
                ),
                modules: modules(),
                schemaVersion: 2,
              ),
              throwsStateError,
            );
            db = await fixture.open();
          } else {
            expect(
              (await db.forOrganization(orgA).parties.list(Pagination())).isOk,
              isTrue,
            );
          }
        },
      );

      test(
        'plugin chain is independent, forward-only and protects core DDL',
        () async {
          final migrator = db.pluginMigrator(
            clock: FixedClock(DateTime.utc(2026)),
            newId: () => id(40),
          );
          final step = PluginSchemaMigration(
            version: 1,
            hash: 'a' * 64,
            changes: [
              CreateTable(
                SchemaTable(
                  name: 'plg_demo_items',
                  tenant: true,
                  references: [
                    SchemaReference(
                      table: 'core_organization',
                      columns: ['org_id'],
                      targetColumns: ['id'],
                    ),
                  ],
                  columns: [
                    const SchemaColumn('org_id', StorageType.text),
                    const SchemaColumn('id', StorageType.text),
                    const SchemaColumn('value_minor', StorageType.int64),
                  ],
                ),
              ),
            ],
          );
          expect((await migrator.apply('plg_demo', [step])).isOk, isTrue);
          expect((await migrator.apply('plg_demo', [step])).isOk, isTrue);
          await expectLater(migrator.apply('plg_demo', []), throwsStateError);
          await expectLater(
            migrator.apply('plg_demo', [
              PluginSchemaMigration(version: 1, hash: 'b' * 64, changes: []),
            ]),
            throwsStateError,
          );
          await expectLater(
            migrator.apply('plg_demo', [
              PluginSchemaMigration(
                version: 1,
                hash: 'a' * 64,
                changes: [
                  const AddColumn(
                    'party_party',
                    SchemaColumn('hidden', StorageType.text),
                  ),
                ],
              ),
            ]),
            throwsStateError,
          );
        },
      );
    });
  }
}

final class UpgradeModule extends SchemaModule {
  UpgradeModule(this.version, {this.failing = false});
  final int version;
  final bool failing;
  @override
  String get key => 'sample';
  @override
  Set<String> get prefixes => {'sample_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'sample_data',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('name', StorageType.text),
        if (version == 2)
          const SchemaColumn('extra', StorageType.int64, defaultValue: 7),
      ],
    ),
  ];
  @override
  List<SchemaMigration> get migrations => [
    if (version == 2)
      SchemaMigration(
        schemaVersion: 2,
        moduleVersion: 1,
        changes: [
          const AddColumn(
            'sample_data',
            SchemaColumn('extra', StorageType.int64, defaultValue: 7),
          ),
          if (failing)
            CreateIndex(
              'sample_data',
              SchemaIndex('sample_unique_name', ['name'], unique: true),
            ),
        ],
      ),
  ];
}

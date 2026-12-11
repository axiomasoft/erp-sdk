import { useEffect, useRef, useState } from 'react';
import { cellSelectionFeature, cellSpanningFeature, useTable } from '@tanstack/react-table';
import { useVirtualizer } from '@tanstack/react-virtual';
import { formatMoneyDto, isMoneyDto } from '../money';

export interface AxGridColumn {
  readonly key: string;
  readonly title: string;
}

export type AxCellValue = { readonly text: string } | { readonly minor: string; readonly currency: string };

export interface AxGridRow {
  readonly key: { readonly ulid: string };
  readonly cells: Readonly<Record<string, AxCellValue>>;
}

export interface AxWindowPage {
  readonly queryEpoch: number;
  readonly pinnedWatermark: string | null;
  readonly cursor: string | null;
  readonly rows: readonly AxGridRow[];
  readonly pinnedFooterRows: readonly Readonly<Record<string, AxCellValue>>[];
}

export interface AxGridTransport {
  window(request: {
    readonly pinnedWatermark: string | null;
    readonly filters: Readonly<Record<string, unknown>>;
    readonly cursor: string | null;
    readonly queryEpoch: number;
    readonly limit: number;
  }): Promise<AxWindowPage>;
}

function renderCellText(value: unknown): string {
  if (typeof value === 'object' && value !== null) {
    const rec = value as Record<string, unknown>;
    if (typeof rec['text'] === 'string') {
      return rec['text'];
    }
    if (isMoneyDto(value)) {
      return formatMoneyDto(value);
    }
  }
  return '';
}

const features = { cellSelectionFeature, cellSpanningFeature };

export function AxDataGrid(props: {
  readonly columns: readonly AxGridColumn[];
  readonly transport: AxGridTransport;
  readonly filters: Readonly<Record<string, unknown>>;
  readonly epoch: number;
  readonly label?: string;
}) {
  const { columns, transport, filters, epoch, label = 'Data grid' } = props;
  const [anchors, setAnchors] = useState<readonly (string | null)[]>([null]);
  const [index, setIndex] = useState(0);
  const [page, setPage] = useState<AxWindowPage | undefined>(undefined);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);
  const viewport = useRef<HTMLDivElement>(null);
  const pin = useRef<string | null>(null);
  const cursor = anchors[index] ?? null;

  useEffect(() => {
    let current = true;
    setError('');
    setPage(undefined);
    void transport
      .window({ pinnedWatermark: pin.current, filters, cursor, queryEpoch: epoch, limit: 80 })
      .then((result) => {
        if (current && result.queryEpoch === epoch) {
          pin.current = result.pinnedWatermark;
          setPage(result);
        }
      })
      .catch((e: unknown) => {
        if (current) setError(String(e));
      });
    return () => {
      current = false;
    };
  }, [transport, filters, cursor, epoch, retry]);

  const table = useTable<typeof features, AxGridRow>({
    features,
    data: [...(page?.rows ?? [])],
    columns: columns.map((c) => ({ id: c.key, accessorFn: (row) => renderCellText(row.cells[c.key]) })),
    getRowId: (row) => row.key.ulid,
  });

  const rows = table.getRowsInDisplayOrder();
  const virtual = useVirtualizer({
    count: rows.length,
    getScrollElement: () => viewport.current,
    estimateSize: () => 32,
    initialRect: { width: 720, height: 256 },
    overscan: 4,
  });

  const next = () => {
    if (!page?.cursor) return;
    setAnchors([...anchors.slice(0, index + 1), page.cursor]);
    setIndex(index + 1);
  };

  return (
    <section
      aria-label={label}
      onKeyDown={(e) => {
        if (e.key === 'PageDown' && page?.cursor) {
          e.preventDefault();
          next();
        }
        if (e.key === 'PageUp' && index > 0) {
          e.preventDefault();
          setIndex(index - 1);
        }
      }}
    >
      <div role="grid" tabIndex={0} aria-rowcount={rows.length}>
        <div role="row">
          {columns.map((c) => (
            <span role="columnheader" style={{ display: 'inline-block', width: 180 }} key={c.key}>
              {c.title}
            </span>
          ))}
        </div>
        <div ref={viewport} style={{ height: 256, overflow: 'auto' }}>
          <div style={{ position: 'relative', height: Math.min(10_000_000, virtual.getTotalSize()) }}>
            {virtual.getVirtualItems().map((item) => {
              const row = rows[item.index];
              return (
                row && (
                  <div role="row" key={row.id} style={{ position: 'absolute', top: item.start, height: 32 }}>
                    {columns.map((c) => (
                      <span role="gridcell" key={c.key} style={{ display: 'inline-block', width: 180 }}>
                        {row.getValue<string>(c.key)}
                      </span>
                    ))}
                  </div>
                )
              );
            })}
          </div>
        </div>
        {page?.pinnedFooterRows.map((footer, i) => (
          <div role="row" aria-label="Totals" key={i}>
            {columns.map((c) => (
              <span role="gridcell" style={{ display: 'inline-block', width: 180 }} key={c.key}>
                {renderCellText(footer[c.key])}
              </span>
            ))}
          </div>
        ))}
      </div>
      <button disabled={index === 0} onClick={() => setIndex(index - 1)}>
        Previous
      </button>
      <button disabled={!page?.cursor} onClick={next}>
        Next
      </button>
      {error && (
        <p role="alert">
          {error} <button onClick={() => setRetry(retry + 1)}>Retry</button>
        </p>
      )}
    </section>
  );
}

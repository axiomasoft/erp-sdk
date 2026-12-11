/** String-only Money DTO (`0` `number` for money). */
export interface MoneyDto {
  readonly minor: string;
  readonly currency: string;
}

export function isMoneyDto(value: unknown): value is MoneyDto {
  if (typeof value !== 'object' || value === null) {
    return false;
  }
  const record = value as Record<string, unknown>;
  return typeof record['minor'] === 'string' && typeof record['currency'] === 'string';
}

export function formatMoneyDto(dto: MoneyDto): string {
  return `${dto.minor} ${dto.currency}`;
}

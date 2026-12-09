// The server rejects a single input message over 16,384 bytes, so a large
// paste must reach it in pieces. Splits at code points, never inside one.
export const maxInputBytes = 16_384;

const encoder = new TextEncoder();

export function chunkTerminalInput(
  data: string,
  limit = maxInputBytes,
): string[] {
  if (encoder.encode(data).length <= limit) return [data];
  const chunks: string[] = [];
  let chunk = "";
  let bytes = 0;
  for (const char of data) {
    const size = encoder.encode(char).length;
    if (bytes + size > limit) {
      chunks.push(chunk);
      chunk = "";
      bytes = 0;
    }
    chunk += char;
    bytes += size;
  }
  if (chunk) chunks.push(chunk);
  return chunks;
}

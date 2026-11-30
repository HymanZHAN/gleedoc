export function runtime() {
  const versions = globalThis.process?.versions;
  // Check Deno and Bun first: both also expose a Node version.
  if (versions?.deno) return "deno";
  if (versions?.bun) return "bun";
  return "nodejs";
}

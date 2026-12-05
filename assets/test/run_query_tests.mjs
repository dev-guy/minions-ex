import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const assets = fileURLToPath(new URL("../", import.meta.url));
const output = mkdtempSync(join(tmpdir(), "minions-query-tests-"));
try {
  const files = ["dashboard_queries.test.mjs", "session_polling.test.mjs"];
  execFileSync(
    join(assets, `../_build/esbuild-${process.platform}-${process.arch}`),
    [
      ...files.map((file) => join(assets, "test", file)),
      "--bundle",
      "--out-extension:.js=.mjs",
      "--platform=node",
      "--format=esm",
      `--outdir=${output}`,
    ],
    { stdio: "inherit" },
  );
  execFileSync(
    process.execPath,
    ["--test", ...files.map((file) => join(output, file))],
    { stdio: "inherit" },
  );
} finally {
  rmSync(output, { recursive: true, force: true });
}

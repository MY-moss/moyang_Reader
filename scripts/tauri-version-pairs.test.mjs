import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { URL } from "node:url";

const root = new URL("../", import.meta.url);
const npmLock = JSON.parse(readFileSync(new URL("package-lock.json", root), "utf8"));
const cargoLock = readFileSync(new URL("src-tauri/Cargo.lock", root), "utf8");
const packages = cargoLock.split(/^\[\[package\]\]\s*$/m).slice(1);

function releaseLine(version) {
  // The Tauri CLI requires the JS and Rust plugin major/minor releases to match.
  const match = /^(\d+\.\d+)\.\d+(?:[-+].+)?$/.exec(version);
  assert.ok(match, `Unexpected locked version: ${version}`);
  return match[1];
}

test("Tauri plugin lockfiles agree before starting native builds", () => {
  const names = Object.keys(npmLock.packages[""].dependencies)
    .filter((name) => name.startsWith("@tauri-apps/plugin-"));
  assert.ok(names.includes("@tauri-apps/plugin-updater"), "expected the desktop updater");
  for (const name of names) {
    const rustName = name.replace("@tauri-apps/", "tauri-");
    const entries = packages.filter((block) => block.split(/\r?\n/).includes(`name = "${rustName}"`));
    assert.equal(entries.length, 1, `Expected one locked native version for ${rustName}`);
    const native = /^version = "([^"]+)"\r?$/m.exec(entries[0])?.[1];
    const guest = npmLock.packages[`node_modules/${name}`]?.version;
    assert.ok(native && guest, `Missing locked version for ${name} / ${rustName}`);
    assert.equal(releaseLine(guest), releaseLine(native),
      `Upgrade both lockfiles together: ${name} ${guest} / ${rustName} ${native}`);
  }
});

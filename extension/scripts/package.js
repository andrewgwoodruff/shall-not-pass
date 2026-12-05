// Builds the store uploads from one copy of the code: only the files the
// extension runs, nothing from tests or tooling.
//
//   dist/shall-not-pass-<version>.zip          Chrome Web Store (manifest.json as is)
//   dist/shall-not-pass-<version>-firefox.zip  Firefox Add-ons
//   dist/firefox/                              the Firefox build, unzipped, for web-ext
//
// manifest.json is written for Chrome. The Firefox manifest is derived from
// it here, so the two can't drift apart.
import { execFileSync } from "node:child_process";
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { firefoxManifest } from "./manifests.js";

const root = new URL("..", import.meta.url).pathname;
const manifest = JSON.parse(readFileSync(`${root}/manifest.json`, "utf8"));
const FILES = ["src", "icons"];

function zip(dir, out) {
  rmSync(`${root}/${out}`, { force: true });
  execFileSync("zip", ["-qr", `${root}/${out}`, "manifest.json", ...FILES, "-x", "*.DS_Store"], { cwd: dir, stdio: "inherit" });
  console.log(`Wrote extension/${out}`);
}

mkdirSync(`${root}/dist`, { recursive: true });

// Chrome: straight from the source folder.
zip(root, `dist/shall-not-pass-${manifest.version}.zip`);

// Firefox: the same files with the Firefox manifest.
const firefox = `${root}/dist/firefox`;
rmSync(firefox, { recursive: true, force: true });
mkdirSync(firefox, { recursive: true });
for (const f of FILES) cpSync(`${root}/${f}`, `${firefox}/${f}`, { recursive: true });
writeFileSync(`${firefox}/manifest.json`, JSON.stringify(firefoxManifest(manifest), null, 2) + "\n");
zip(firefox, `dist/shall-not-pass-${manifest.version}-firefox.zip`);

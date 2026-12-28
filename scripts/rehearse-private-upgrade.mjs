// Run only on a disposable Windows host. The signed public 0.18.1 ZIP is the input.
// The download/staging of the unsigned candidate is intentionally NOT impersonated.
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";
import { execFileSync } from "node:child_process";
import { setTimeout as pause } from "node:timers/promises";
import { chromium } from "@playwright/test";
import JSZip from "jszip";
import { unusedLocalPort, startTestProcess } from "./test-process.mjs";
import { updateArchive } from "./prepare-online-update.mjs";

const oldVersion = "0.18.1";
const oldHash = "ad239019edb3265f9bccd3d9fedd82ea4a74fc523e4ba83bce2b8bb9a2445172";
const appName = "Moyang Reader Next.exe";
const {version} = JSON.parse(fs.readFileSync("package.json"));
const pointer = JSON.parse(fs.readFileSync("release/latest.json"));
assert.match(version, /^\d+\.\d+\.\d+-rc\.\d+$/);
assert.equal(process.platform, "win32");
assert.equal(process.env.MOYANG_DISPOSABLE_RUNNER, "1", "Use only a disposable Windows test session");
const oldBytes = fs.readFileSync(process.argv[2]);
const sha = (b) => crypto.createHash("sha256").update(b).digest("hex");
assert.equal(sha(oldBytes), oldHash, "wrong or corrupt official release archive");
const isolated = fs.mkdtempSync(path.join(os.tmpdir(), "reader-rehearsal-"));
const oldRoot = path.join(isolated, "existing");
const library = path.join(isolated, "sample-library");
const documentPath = path.join(library, "reader-fixture.md");
const sample = "# Candidate rehearsal\n\nSynthetic reading library.\n";
fs.mkdirSync(library); fs.writeFileSync(documentPath, sample);
const updates = path.join(oldRoot, "updates");
const next = path.join(updates, "candidate");
const entry = path.join(oldRoot, appName);
const executable = path.join(next, appName);
const helper = path.resolve("src-tauri/src/activate-update.ps1");
const port = await unusedLocalPort(), endpoint = "http://127.0.0.1:" + port;
const env = { ...process.env, MOYANG_DATA_DIR:path.join(isolated,"data"),
  MOYANG_AI_DATA_DIR:path.join(isolated,"ai"), WEBVIEW2_USER_DATA_FOLDER:path.join(isolated,"webview"),
  CODEX_HOME:path.join(isolated,"clients","a"), CLAUDE_CONFIG_DIR:path.join(isolated,"clients","b"),
  WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS:"--remote-debugging-port="+port };
async function unpack(bytes,root) {
  const zip = await JSZip.loadAsync(bytes, {checkCRC32:true});
  for (const [name, file] of Object.entries(zip.files)) {
    assert(!path.isAbsolute(name) && !name.includes("\\") && !name.split("/").includes(".."));
    const dest=path.join(root,name);
    if (file.dir) {fs.mkdirSync(dest,{recursive:true});continue;}
    fs.mkdirSync(path.dirname(dest),{recursive:true});fs.writeFileSync(dest,await file.async("nodebuffer"));
  }
}
const archive = await updateArchive(path.join("release",pointer.directory));
assert.equal(archive.manifest.version,version);
await unpack(oldBytes,oldRoot);
await unpack(archive.bytes,next);
const manifest=JSON.parse(fs.readFileSync(path.join(next,"SHA256.json")));
for (const {name,sha256} of manifest.files) assert.equal(sha(fs.readFileSync(path.join(next,name))),sha256);
const originalHash=sha(fs.readFileSync(entry));
const marker = {id:"rehearsal-bookmark",title:"Preserved cross-version bookmark",location:{path:documentPath},created:1720000000000};
let browser,page;
async function attach(expected) {
  const until=Date.now()+60000;
  while(Date.now()<until) {
    try {
      if (!browser) browser=await chromium.connectOverCDP(endpoint,{timeout:1500});
      page=browser.contexts().flatMap(c=>c.pages()).find(p=>p.url().includes("tauri.localhost")||p.url().startsWith("tauri://localhost"));
      if (page && await page.getByRole("combobox",{name:"工作空间",exact:true}).isVisible() && await invoke("plugin:app|version")===expected) return;
    } catch { /* WebView startup */ }
    await pause(250);
  }
  throw new Error("Actual GUI did not report expected native version "+expected);
}
function invoke(cmd,args={}) {return page.evaluate(([c,a])=>window.__TAURI_INTERNALS__.invoke(c,a),[cmd,args]);}
async function endApp() {
  await invoke("close_window").catch(()=>{});
  if(browser) await browser.close().catch(()=>{});
  browser=page=null;
  for(let i=0;i<100;i++){ if(!await globalThis.fetch(endpoint+"/json/version",{signal:globalThis.AbortSignal.timeout(400)}).then(r=>r.ok).catch(()=>false)) return; await pause(100); }
  throw new Error("Old WebView still active");
}
function launch(exe,args=[]) {return startTestProcess(exe,args,{env});}
async function verifyData(expected) {
  await attach(expected);
  assert.equal(await invoke("plugin:app|version"),expected);
  await page.waitForFunction(()=>document.documentElement.dataset.theme==="dark",null,{timeout:20000});
  assert.equal(JSON.parse(await invoke("read_app_settings")).theme,"dark");
  const marks=await invoke("bookroom_request",{request:{action:"metadata.list",category:"bookmark"}});
  assert.deepEqual(marks.find(m=>m.id===marker.id),marker);
  const state=await invoke("extension_request",{operation:"load",payload:{}});
  assert.ok(state.installed.some(x=>x.package.id==="moyang.reading-report" && x.enabled));
  const workspaces=await page.evaluate(()=>JSON.parse(window.localStorage.getItem("moyang-reader-mounted-workspaces")||"[]"));
  assert.ok(workspaces.some(w=>path.normalize(w.path).toLowerCase()===library.toLowerCase()), "library mount lost");
  assert.equal(fs.readFileSync(documentPath,"utf8"),sample);
}
try {
  launch(entry,[library]);
  await attach(oldVersion);
  const tour=page.getByRole("button",{name:"关闭使用教程",exact:true});
  if(await tour.isVisible()) await tour.click();
  await page.getByRole("button",{name:"设置",exact:true}).click();
  await page.getByRole("combobox",{name:"主题",exact:true}).selectOption("dark");
  await page.getByRole("button",{name:"关闭设置",exact:true}).click();
  await page.getByRole("button",{name:"插件市场",exact:true}).click();
  await page.locator(".extension-row").filter({hasText:"阅读概览"}).click();
  await page.getByRole("button",{name:"安装扩展",exact:true}).click();
  await page.getByRole("button",{name:"停用",exact:true}).waitFor();
  await invoke("bookroom_request",{request:{action:"metadata.put",category:"bookmark",item:marker}});
  await verifyData(oldVersion);
  await endApp();
  // This is a post-download activation rehearsal; the public feed stays on 0.18.1.
  fs.copyFileSync(helper,path.join(next,"activate-update.ps1"));
  fs.writeFileSync(path.join(next,"online-update.json"),JSON.stringify({version,previous_exe:entry}));
  execFileSync("powershell.exe",["-NoProfile","-NonInteractive","-File",path.join(next,"activate-update.ps1"),"-OldProcessId","2147483647"],{env,timeout:100000,stdio:"inherit"});
  assert.equal(JSON.parse(fs.readFileSync(path.join(updates,"latest.json"))).directory,"candidate");
  await verifyData(version);
  await endApp();
  launch(entry); // Original executable must forward to the candidate.
  await verifyData(version);
  await endApp();
  // Documented first-upgrade rollback: no previous.json exists. Keep the pointer for recovery.
  fs.renameSync(path.join(updates,"latest.json"),path.join(updates,"latest-before-rollback.json"));
  launch(entry);
  await verifyData(oldVersion);
  await endApp();
  assert.equal(sha(fs.readFileSync(entry)),originalHash);
  assert.equal(sha(fs.readFileSync(executable)),manifest.files.find(f=>f.name===appName).sha256);
  console.log(JSON.stringify({old:oldVersion,candidate:version,oldZipSha256:oldHash,candidateZipSha256:sha(archive.bytes),
  verified:["old ZIP launched","real activation helper","original EXE forwarded","old EXE restored","theme, mounted library, SQLite bookmark, enabled extension and original bytes preserved"],
  notTested:["production signature and remote delivery of candidate"]}));
} finally { if(page) await endApp().catch(()=>{}); }

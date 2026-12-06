import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";

// ---- Fake File System Access handles over the real file system ----
export const err = (name, msg) => Object.assign(new Error(msg || name), { name });

// Like FileSystemWritableFileStream: a WritableStream with a write() helper.
export class FakeWritable extends WritableStream {
  async write(data) { const w = this.getWriter(); await w.write(data); w.releaseLock(); }
}

export class FileHandle {
  constructor(p) { this.path = p; this.kind = "file"; this.name = path.basename(p); }
  async getFile() {
    let st;
    try { st = await fsp.stat(this.path); } catch { throw err("NotFoundError"); }
    const p = this.path;
    return {
      name: this.name, size: st.size, lastModified: Math.floor(st.mtimeMs),
      stream: () => {
        const nodeStream = fs.createReadStream(p);
        return new ReadableStream({
          start(c) { nodeStream.on("data", d => c.enqueue(new Uint8Array(d))); nodeStream.on("end", () => c.close()); nodeStream.on("error", e => c.error(e)); },
          cancel() { nodeStream.destroy(); },
        });
      },
      text: () => fsp.readFile(p, "utf8"),
    };
  }
  async createWritable() {
    // Like Chrome: write to a swap file, rename over the target on close, discard on abort.
    const swap = this.path + ".crswap";
    await fsp.writeFile(swap, "");
    const target = this.path;
    let fd = await fsp.open(swap, "w");
    return new FakeWritable({
      async write(chunk) { await fd.write(typeof chunk === "string" ? Buffer.from(chunk) : chunk); },
      async close() { await fd.close(); await fsp.rename(swap, target); },
      async abort() { await fd.close(); await fsp.rm(swap, { force: true }); },
    });
  }
}

export class DirHandle {
  constructor(p) { this.path = p; this.kind = "directory"; this.name = path.basename(p); }
  async queryPermission() { return "granted"; }
  async requestPermission() { return "granted"; }
  async isSameEntry(o) { return o && o.path === this.path; }
  async *entries() {
    let names;
    try { names = await fsp.readdir(this.path); } catch { throw err("NotFoundError"); }
    for (const n of names) {
      const full = path.join(this.path, n);
      const st = await fsp.lstat(full);
      if (st.isSymbolicLink()) continue; // Chrome does not list links either way we rely on
      yield [n, st.isDirectory() ? new DirHandle(full) : new FileHandle(full)];
    }
  }
  async getDirectoryHandle(name, { create = false } = {}) {
    const full = path.join(this.path, name);
    if (!fs.existsSync(this.path)) throw err("NotFoundError", "parent gone");
    if (fs.existsSync(full)) {
      if (!fs.statSync(full).isDirectory()) throw err("TypeMismatchError");
      return new DirHandle(full);
    }
    if (!create) throw err("NotFoundError");
    await fsp.mkdir(full); // not recursive: like a real handle, never rebuilds a missing parent
    return new DirHandle(full);
  }
  async getFileHandle(name, { create = false } = {}) {
    const full = path.join(this.path, name);
    if (!fs.existsSync(this.path)) throw err("NotFoundError", "parent gone");
    if (fs.existsSync(full)) {
      if (fs.statSync(full).isDirectory()) throw err("TypeMismatchError");
      return new FileHandle(full);
    }
    if (!create) throw err("NotFoundError");
    await fsp.writeFile(full, "");
    return new FileHandle(full);
  }
  async removeEntry(name, { recursive = false } = {}) {
    const full = path.join(this.path, name);
    const st = await fsp.stat(full).catch(() => null);
    if (!st) throw err("NotFoundError");
    if (st.isDirectory()) {
      if (!recursive && (await fsp.readdir(full)).length) throw err("InvalidModificationError");
      await fsp.rm(full, { recursive: true });
    } else await fsp.rm(full);
  }
}


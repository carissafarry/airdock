import Foundation

/// Halaman web untuk browser (F4): daftar isi folder, upload banyak file dengan progress per file,
/// buat folder. Upload memakai PUT, jadi file mengalir langsung ke SSD lewat jalur yang sama dengan Finder.
enum WebUI {
    static let html = #"""
<!doctype html>
<html lang="id">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<title>AirDock</title>
<style>
:root {
  --bg: #f4f5f7; --card: #ffffff; --text: #16181d; --muted: #6b7280; --line: #e3e5ea;
  --accent: #0a66d8; --accent-text: #ffffff; --ok: #138a4a; --err: #c62828; --bar: #dfe6f2;
}
@media (prefers-color-scheme: dark) {
  :root { --bg: #111317; --card: #1b1e24; --text: #eceef2; --muted: #9aa1ad; --line: #2a2e36;
          --accent: #4c9bff; --accent-text: #0b0d10; --ok: #4cc38a; --err: #ff6b6b; --bar: #2a3240; }
}
* { box-sizing: border-box; }
body { margin: 0; font: 16px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
       background: var(--bg); color: var(--text); }
header { position: sticky; top: 0; z-index: 2; background: var(--bg);
         padding: max(12px, env(safe-area-inset-top)) 16px 8px; border-bottom: 1px solid var(--line); }
h1 { font-size: 20px; margin: 0 0 4px; }
.crumbs { font-size: 14px; color: var(--muted); overflow-wrap: anywhere; }
.crumbs a { color: var(--accent); text-decoration: none; }
main { padding: 12px 16px 48px; max-width: 760px; margin: 0 auto; }
.actions { display: flex; gap: 8px; flex-wrap: wrap; margin: 4px 0 12px; }
button, .btn { appearance: none; border: 0; border-radius: 10px; padding: 11px 16px; font: inherit;
               font-weight: 600; cursor: pointer; background: var(--accent); color: var(--accent-text); }
button.secondary { background: var(--card); color: var(--text); border: 1px solid var(--line); }
button:disabled { opacity: .5; }
.card { background: var(--card); border: 1px solid var(--line); border-radius: 12px; overflow: hidden; margin-bottom: 14px; }
.row { display: flex; align-items: center; gap: 10px; padding: 11px 14px; border-top: 1px solid var(--line); min-height: 48px; }
.row:first-child { border-top: 0; }
.row .icon { width: 22px; text-align: center; flex: none; }
.row .name { flex: 1; min-width: 0; overflow-wrap: anywhere; }
.row a.name { color: var(--text); text-decoration: none; }
.row .meta { color: var(--muted); font-size: 13px; flex: none; text-align: right; }
.empty { padding: 18px 14px; color: var(--muted); }
.up .name { font-size: 14px; }
.bar { height: 6px; background: var(--bar); border-radius: 3px; overflow: hidden; margin-top: 6px; }
.bar > div { height: 100%; width: 0; background: var(--accent); transition: width .2s; }
.ok { color: var(--ok); } .err { color: var(--err); }
.status { font-size: 13px; color: var(--muted); margin: -4px 0 12px; }
#drop { border: 2px dashed var(--line); border-radius: 12px; padding: 14px; text-align: center; color: var(--muted);
        margin-bottom: 14px; font-size: 14px; }
#drop.over { border-color: var(--accent); color: var(--accent); }
h2 { font-size: 15px; margin: 16px 0 8px; color: var(--muted); font-weight: 600; }
</style>
</head>
<body>
<header>
  <h1>AirDock</h1>
  <div class="crumbs" id="crumbs"></div>
</header>
<main>
  <div class="actions">
    <button id="pick">Pilih file…</button>
    <button class="secondary" id="pick-folder" hidden>Pilih folder…</button>
    <button class="secondary" id="mkdir">Folder baru</button>
    <button class="secondary" id="refresh">Muat ulang</button>
    <button class="secondary" id="tidy">Rapikan foto iPhone</button>
    <button class="secondary" id="tidy-mov">Hapus video Live Photo</button>
  </div>
  <div class="card" id="tidy-panel" hidden>
    <div class="row" style="display:block">
      <strong id="tidy-title">Rapikan foto iPhone</strong>
      <div class="meta" style="text-align:left;margin-top:4px" id="tidy-desc"></div>
      <div id="tidy-live-row" style="margin-top:10px;font-size:15px">
        <div style="margin-bottom:4px">Live Photo yang dipotong/diedit:</div>
        <label style="display:flex;gap:8px;align-items:center"><input type="radio" name="tidy-prefer" id="tidy-prefer-live" value="live" checked> Simpan versi Live (IMG_E…, bisa jadi Live Photo lagi)</label>
        <label style="display:flex;gap:8px;align-items:center"><input type="radio" name="tidy-prefer" id="tidy-prefer-original" value="original"> Simpan versi asli 4:3 (Live-nya hilang)</label>
      </div>
      <div id="tidy-list" style="margin-top:8px;font-size:14px;max-height:320px;overflow:auto"></div>
      <div class="actions" style="margin:12px 0 0">
        <button id="tidy-apply">Jalankan</button>
        <button class="secondary" id="tidy-cancel">Batal</button>
      </div>
    </div>
  </div>
  <div class="status" id="space"></div>
  <input type="file" id="files" multiple hidden>
  <input type="file" id="folder-input" webkitdirectory multiple hidden>
  <div id="drop">Atau seret file / folder ke sini. Tanggal asli file ikut tersimpan.</div>
  <div id="uploads-wrap" hidden>
    <h2 id="uploads-title">Upload</h2>
    <div class="card up" id="uploads"></div>
  </div>
  <h2>Isi folder</h2>
  <div class="card" id="list"><div class="empty">Memuat…</div></div>
</main>
<script>
(function () {
  "use strict";
  var path = location.pathname.replace(/\/?$/, "/");
  var $ = function (id) { return document.getElementById(id); };
  var queue = [], active = 0, MAX_PARALLEL = 2, done = 0, failed = 0;

  // Satuan desimal (1 GB = 1000³ byte), sama seperti Finder dan aplikasi AirDock.
  function fmtSize(n) {
    if (n < 1000) return n + " B";
    var u = ["KB", "MB", "GB", "TB"], i = -1;
    do { n /= 1000; i++; } while (n >= 1000 && i < u.length - 1);
    return n.toFixed(n < 10 ? 1 : 0).replace(".", ",") + " " + u[i];
  }
  function fmtDate(t) {
    var d = new Date(t * 1000);
    return d.toLocaleDateString("id-ID", { day: "numeric", month: "short", year: "numeric" }) + " " +
           d.toLocaleTimeString("id-ID", { hour: "2-digit", minute: "2-digit" });
  }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }

  function renderCrumbs() {
    var c = $("crumbs"); c.textContent = "";
    var parts = path.split("/").filter(Boolean), acc = "/";
    var a = el("a", null, "SSD"); a.href = "/"; c.appendChild(a);
    parts.forEach(function (p) {
      acc += p + "/";
      c.appendChild(document.createTextNode(" / "));
      var l = el("a", null, decodeURIComponent(p)); l.href = acc; c.appendChild(l);
    });
  }

  function load() {
    fetch(path + "?format=json", { cache: "no-store", credentials: "same-origin" })
      .then(function (r) { if (!r.ok) throw new Error(r.status + " " + r.statusText); return r.json(); })
      .then(render)
      .catch(function (e) {
        $("list").innerHTML = "";
        $("list").appendChild(el("div", "empty err", "Gagal memuat: " + e.message));
      });
  }

  function render(data) {
    var list = $("list"); list.textContent = "";
    if (data.free != null) $("space").textContent = "Sisa ruang SSD: " + fmtSize(data.free);
    var items = data.items.slice().sort(function (a, b) {
      if (a.dir !== b.dir) return a.dir ? -1 : 1;
      return a.name.localeCompare(b.name, "id", { numeric: true, sensitivity: "base" });
    });
    if (!items.length) { list.appendChild(el("div", "empty", "Folder kosong")); return; }
    items.forEach(function (it) {
      var row = el("div", "row");
      row.appendChild(el("span", "icon", it.dir ? "📁" : "📄"));
      var name = el("a", "name", it.name);
      name.href = it.dir ? it.href : it.href + "?download=1";
      row.appendChild(name);
      row.appendChild(el("span", "meta", it.dir ? fmtDate(it.mtime) : fmtSize(it.size)));
      list.appendChild(row);
    });
  }

  function isJunk(name) { return name === ".DS_Store" || name.indexOf("._") === 0; }

  // Bagian path relatif ("Liburan/Hari 1/") jadi URL ter-encode per segmen.
  function encodeRel(rel) {
    return rel.split("/").filter(Boolean).map(encodeURIComponent).map(function (s) { return s + "/"; }).join("");
  }

  // Buat folder (dan induknya) sekali per path, berurutan. 201 = dibuat, 405 = sudah ada.
  var dirPromises = {};
  function ensureDir(base, rel) {
    var segs = rel.split("/").filter(Boolean), chain = Promise.resolve(), acc = base;
    segs.forEach(function (seg) {
      acc += encodeURIComponent(seg) + "/";
      var url = acc;
      chain = chain.then(function () {
        if (!dirPromises[url]) {
          dirPromises[url] = fetch(url, { method: "MKCOL", credentials: "same-origin" }).then(function (r) {
            if (r.status !== 201 && r.status !== 405) { delete dirPromises[url]; throw new Error("folder " + seg + ": " + r.status); }
          });
        }
        return dirPromises[url];
      });
    });
    return chain;
  }

  // Baca isi folder yang diseret (FileSystemEntry), rekursif.
  function walk(entry, rel) {
    if (entry.isFile) {
      return new Promise(function (res) { entry.file(function (f) { res([{ file: f, rel: rel }]); }, function () { res([]); }); });
    }
    if (!entry.isDirectory) return Promise.resolve([]);
    var reader = entry.createReader(), all = [];
    return new Promise(function (res) {
      (function more() {
        reader.readEntries(function (batch) {
          if (!batch.length) {
            Promise.all(all.map(function (e) { return walk(e, rel + entry.name + "/"); }))
              .then(function (lists) { res([].concat.apply([], lists)); });
            return;
          }
          all = all.concat(Array.prototype.slice.call(batch));
          more();
        }, function () { res([]); });
      })();
    });
  }

  function addFiles(files) {
    addItems(Array.prototype.map.call(files || [], function (f) {
      var rp = f.webkitRelativePath || "";
      var rel = rp && rp.lastIndexOf("/") > 0 ? rp.slice(0, rp.lastIndexOf("/") + 1) : "";
      return { file: f, rel: rel };
    }));
  }

  // Dipakai tes otomatis untuk memasukkan file berstruktur folder.
  window.__airdockAddItems = function (items) { addItems(items); };

  function addItems(items) {
    items = items.filter(function (it) { return !isJunk(it.file.name); });
    if (!items.length) return;
    $("uploads-wrap").hidden = false;
    items.forEach(function (it) {
      var f = it.file;
      var row = el("div", "row");
      var box = el("div", "name");
      var title = el("div", null, it.rel + f.name);
      var info = el("div", "meta", fmtSize(f.size) + " · menunggu");
      info.style.textAlign = "left";
      var bar = el("div", "bar"); var fill = el("div"); bar.appendChild(fill);
      box.appendChild(title); box.appendChild(info); box.appendChild(bar);
      row.appendChild(box);
      $("uploads").appendChild(row);
      queue.push({ file: f, info: info, fill: fill, base: path, rel: it.rel, dir: path + encodeRel(it.rel) });
    });
    updateTitle();
    pump();
  }

  function updateTitle() {
    var total = $("uploads").children.length;
    $("uploads-title").textContent = "Upload: " + done + " selesai" + (failed ? ", " + failed + " gagal" : "") + " dari " + total;
  }

  function pump() {
    while (active < MAX_PARALLEL && queue.length) upload(queue.shift());
  }

  // "foto.jpg" -> "foto (2).jpg"
  function variant(name, n) {
    if (n < 2) return name;
    var dot = name.lastIndexOf(".");
    if (dot <= 0) return name + " (" + n + ")";
    return name.slice(0, dot) + " (" + n + ")" + name.slice(dot);
  }

  // Cari nama yang belum dipakai di folder tujuan (HEAD 404 = bebas).
  function freeName(dir, name, n) {
    var candidate = variant(name, n);
    return fetch(dir + encodeURIComponent(candidate), { method: "HEAD", cache: "no-store", credentials: "same-origin" })
      .then(function (r) {
        if (r.status === 404) return candidate;
        if (n >= 100) throw new Error("terlalu banyak file bernama sama");
        return freeName(dir, name, n + 1);
      });
  }

  function upload(job, attempt) {
    if (!attempt) { attempt = 1; active++; }
    job.info.textContent = fmtSize(job.file.size) + " · menyiapkan";
    ensureDir(job.base, job.rel).then(function () {
      return freeName(job.dir, job.file.name, attempt);
    }).then(function (name) {
      send(job, name, attempt);
    }).catch(function (e) {
      job.info.textContent = "Gagal: " + e.message; job.info.className = "meta err"; failed++;
      active--; updateTitle(); pump();
    });
  }

  function send(job, name, attempt) {
    var xhr = new XMLHttpRequest();
    var url = job.dir + encodeURIComponent(name);
    var start = Date.now();
    xhr.open("PUT", url, true);
    xhr.setRequestHeader("If-None-Match", "*");
    if (job.file.lastModified) xhr.setRequestHeader("X-OC-Mtime", String(Math.floor(job.file.lastModified / 1000)));
    xhr.upload.onprogress = function (e) {
      if (!e.lengthComputable) return;
      var pct = Math.floor(e.loaded / e.total * 100);
      job.fill.style.width = pct + "%";
      var secs = (Date.now() - start) / 1000;
      var speed = secs > 0 ? " · " + fmtSize(e.loaded / secs) + "/s" : "";
      job.info.textContent = fmtSize(e.loaded) + " / " + fmtSize(e.total) + " · " + pct + "%" + speed;
    };
    xhr.onload = function () {
      if (xhr.status === 412 && attempt < 100) {
        // Nama keburu dipakai upload lain: cari nama berikutnya.
        upload(job, attempt + 1);
        return;
      }
      if (xhr.status >= 200 && xhr.status < 300) {
        job.fill.style.width = "100%";
        job.info.textContent = fmtSize(job.file.size) + " · selesai" + (name !== job.file.name ? " sebagai " + name : "");
        job.info.className = "meta ok"; done++;
        if (job.base === path) load();
      } else {
        job.info.textContent = "Gagal: " + xhr.status + " " + (xhr.responseText || xhr.statusText).trim();
        job.info.className = "meta err"; failed++;
      }
      finish();
    };
    xhr.onerror = function () {
      job.info.textContent = "Gagal: koneksi terputus"; job.info.className = "meta err"; failed++;
      finish();
    };
    function finish() { active--; updateTitle(); pump(); }
    xhr.send(job.file);
    job.info.textContent = fmtSize(job.file.size) + " · mengirim";
  }

  $("pick").onclick = function () { $("files").click(); };
  $("files").onchange = function (e) { addFiles(e.target.files); e.target.value = ""; };
  $("refresh").onclick = load;
  $("mkdir").onclick = function () {
    var name = prompt("Nama folder baru:");
    if (!name) return;
    if (name.indexOf("/") >= 0) { alert("Nama folder tidak boleh mengandung /"); return; }
    fetch(path + encodeURIComponent(name) + "/", { method: "MKCOL", credentials: "same-origin" })
      .then(function (r) {
        if (r.status === 201) load();
        else if (r.status === 405) alert("Folder atau file dengan nama itu sudah ada");
        else alert("Gagal membuat folder: " + r.status);
      });
  };
  var drop = $("drop");
  ["dragenter", "dragover"].forEach(function (t) {
    document.addEventListener(t, function (e) { e.preventDefault(); drop.classList.add("over"); });
  });
  ["dragleave", "drop"].forEach(function (t) {
    document.addEventListener(t, function (e) { e.preventDefault(); drop.classList.remove("over"); });
  });
  document.addEventListener("drop", function (e) {
    var items = e.dataTransfer.items;
    if (items && items.length && items[0].webkitGetAsEntry) {
      var entries = [];
      for (var i = 0; i < items.length; i++) {
        var en = items[i].webkitGetAsEntry && items[i].webkitGetAsEntry();
        if (en) entries.push(en);
      }
      Promise.all(entries.map(function (en) { return walk(en, ""); }))
        .then(function (lists) { addItems([].concat.apply([], lists)); });
    } else {
      addFiles(e.dataTransfer.files);
    }
  });
  if ("webkitdirectory" in document.createElement("input") && !/iPhone|iPad|iPod/.test(navigator.userAgent)) {
    $("pick-folder").hidden = false;
  }
  $("pick-folder").onclick = function () { $("folder-input").click(); };
  $("folder-input").onchange = function (e) { addFiles(e.target.files); e.target.value = ""; };
  window.addEventListener("beforeunload", function (e) {
    if (active || queue.length) { e.preventDefault(); e.returnValue = ""; }
  });

  // Rapikan foto iPhone: tampilkan rencana dulu, jalankan hanya setelah disetujui.
  function tidyRequest(mode) {
    var extra = tidyTarget === "mov" ? "&target=mov" : ($("tidy-prefer-original").checked ? "&prefer=original" : "");
    return fetch(path + "?tidy=" + mode + extra, { method: "POST", headers: { "X-AirDock": "1" }, credentials: "same-origin" })
      .then(function (r) { if (!r.ok) throw new Error(r.status + " " + r.statusText); return r.json(); });
  }
  // "photos" = Rapikan foto iPhone, "mov" = Hapus video Live Photo.
  var tidyTarget = "photos";
  function tidyPreview() {
    var isMov = tidyTarget === "mov";
    $("tidy-title").textContent = isMov ? "Hapus video Live Photo" : "Rapikan foto iPhone";
    tidyRequest("preview").then(function (data) {
      var list = $("tidy-list"); list.textContent = "";
      var del = data.actions.filter(function (a) { return a.op === "delete"; });
      $("tidy-panel").hidden = false;
      // Pilihan Live Photo hanya muncul kalau folder ini memang punya Live Photo yang dipotong/diedit.
      $("tidy-live-row").style.display = !isMov && data.livePhotos ? "block" : "none";
      var keepOriginal = $("tidy-prefer-original").checked;
      var liveNote = data.livePhotos
        ? " " + data.livePhotos + " Live Photo: " + (keepOriginal
            ? "versi asli 4:3 disimpan, pasangan IMG_E… (foto + video) dihapus."
            : "pasangan IMG_E… (foto + video) disimpan supaya bisa jadi Live Photo lagi, versi aslinya dihapus.")
        : "";
      $("tidy-apply").hidden = false;
      if (!del.length) {
        $("tidy-desc").textContent = isMov
          ? "Tidak ada video .MOV yang punya foto bernama sama di folder ini."
          : "Tidak ada yang perlu dirapikan di folder ini.";
        $("tidy-apply").disabled = true;
        return;
      }
      $("tidy-apply").disabled = false;
      $("tidy-desc").textContent = isMov
        ? "Video .MOV yang punya foto bernama sama dihapus; fotonya tetap ada sebagai foto biasa: " +
          del.length + " file. Tidak bisa dibatalkan."
        : "Foto biasa: versi asli 4:3 disimpan, foto IMG_E… dihapus. File .AAE dihapus." + liveNote +
          " Total " + del.length + " file. Tidak bisa dibatalkan.";
      del.forEach(function (a) { list.appendChild(el("div", "err", "Hapus: " + a.name)); });
    }).catch(function (e) { alert("Gagal: " + e.message); });
  }
  $("tidy").onclick = function () { tidyTarget = "photos"; tidyPreview(); };
  $("tidy-mov").onclick = function () { tidyTarget = "mov"; tidyPreview(); };
  $("tidy-prefer-live").onchange = tidyPreview;
  $("tidy-prefer-original").onchange = tidyPreview;
  $("tidy-cancel").onclick = function () { $("tidy-panel").hidden = true; };
  $("tidy-apply").onclick = function () {
    $("tidy-apply").disabled = true;
    tidyRequest("apply").then(function (r) {
      $("tidy-desc").textContent = "Selesai: " + r.deleted + " file dihapus" +
        (r.errors.length ? ". Gagal: " + r.errors.join("; ") : ".");
      $("tidy-list").textContent = "";
      $("tidy-apply").disabled = true;
      load();
    }).catch(function (e) { alert("Gagal: " + e.message); $("tidy-apply").disabled = false; });
  };

  renderCrumbs();
  load();
})();
</script>
</body>
</html>
"""#
}

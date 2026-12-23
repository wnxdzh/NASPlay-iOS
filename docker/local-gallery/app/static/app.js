const state = {
  view: "authors", // "authors" | "author"
  authors: [],
  progressMap: {},
  authorSort: "latest", // "latest" | "name"
  volumeSort: "newest", // "newest" | "oldest"
  search: "",
  currentAuthor: null,
  currentVolumes: [],
  reader: {
    open: false,
    mode: localStorage.getItem("pg_reader_mode") || "strip", // "strip" | "paged"
    hudVisible: true,
    volumeData: null,
    pageIndex: 0,
    observer: null,
    saveTimer: null,
  },
};

const els = {
  backBtn: document.getElementById("backBtn"),
  pageTitle: document.getElementById("pageTitle"),
  searchWrap: document.getElementById("searchWrap"),
  searchInput: document.getElementById("searchInput"),
  sortBtn: document.getElementById("sortBtn"),
  rescanBtn: document.getElementById("rescanBtn"),
  mainContent: document.getElementById("mainContent"),
  readerView: document.getElementById("readerView"),
  readerHudTop: document.getElementById("readerHudTop"),
  readerActionDock: document.getElementById("readerActionDock"),
  readerHudBottom: document.getElementById("readerHudBottom"),
  setCoverBtn: document.getElementById("setCoverBtn"),
  downloadBtn: document.getElementById("downloadBtn"),
  deleteBtn: document.getElementById("deleteBtn"),
  deleteConfirmModal: document.getElementById("deleteConfirmModal"),
  deletePreviewImg: document.getElementById("deletePreviewImg"),
  deleteFileName: document.getElementById("deleteFileName"),
  cancelDeleteBtn: document.getElementById("cancelDeleteBtn"),
  confirmDeleteBtn: document.getElementById("confirmDeleteBtn"),
  readerCloseBtn: document.getElementById("readerCloseBtn"),
  readerAuthorTitle: document.getElementById("readerAuthorTitle"),
  readerVolTitle: document.getElementById("readerVolTitle"),
  readerModeSelect: document.getElementById("readerModeSelect"),
  readerVolSelect: document.getElementById("readerVolSelect"),
  readerStage: document.getElementById("readerStage"),
  readerSlider: document.getElementById("readerSlider"),
  readerPageLabel: document.getElementById("readerPageLabel"),
  readerDateLabel: document.getElementById("readerDateLabel"),
  prevVolBtn: document.getElementById("prevVolBtn"),
  nextVolBtn: document.getElementById("nextVolBtn"),
  toast: document.getElementById("toast"),
};

let toastTimer = null;
function showToast(msg) {
  els.toast.textContent = msg;
  els.toast.classList.remove("hidden");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => els.toast.classList.add("hidden"), 2200);
}

async function apiGet(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

async function loadAuthors() {
  const data = await apiGet("/api/authors");
  state.authors = data.authors || [];
  state.progressMap = data.progress || {};
  // Merge localStorage progress if newer
  try {
    const local = JSON.parse(localStorage.getItem("pg_progress") || "{}");
    for (const [aid, p] of Object.entries(local)) {
      if (!state.progressMap[aid] || (p.updatedAt || 0) > (state.progressMap[aid].updatedAt || 0)) {
        state.progressMap[aid] = p;
      }
    }
  } catch (_) {}
  renderAuthorsView(data);
}

function renderAuthorsView(meta = {}) {
  state.view = "authors";
  state.currentAuthor = null;
  els.backBtn.classList.add("hidden");
  els.searchWrap.classList.remove("hidden");
  els.pageTitle.textContent = "本地画廊";
  els.sortBtn.textContent = state.authorSort === "latest" ? "最新更新" : "名称 A-Z";

  const q = state.search.trim().toLowerCase();
  let list = state.authors.filter((a) => !q || a.name.toLowerCase().includes(q));
  if (state.authorSort === "name") {
    list = [...list].sort((a, b) => a.name.localeCompare(b.name, "zh-Hans-CN", { numeric: true }));
  }

  const totalImgs = state.authors.reduce((acc, a) => acc + a.imageCount, 0);
  const statsHtml = `<div class="stats-row">
    <span>共 ${state.authors.length} 位画师 · ${totalImgs.toLocaleString()} 张图片</span>
    <span>点击右上角刷新按钮扫描文库</span>
  </div>`;

  if (!list.length) {
    const emptyMsg = state.authors.length === 0
      ? "尚未扫描文库，请点击右上角 ↻ 按钮扫描硬盘"
      : "没有匹配的画师";
    els.mainContent.innerHTML = `${statsHtml}<div class="empty-state">${emptyMsg}</div>`;
    return;
  }

  const cardsHtml = list
    .map((a) => {
      const prog = state.progressMap[a.id];
      const coverSrc = a.coverId ? `/thumb/${a.coverId}` : "";
      const dateBadge = a.latestDate ? `<span class="card-badge-top">${a.latestDate}</span>` : "";
      return `
        <article class="media-card" data-author-id="${a.id}">
          <div class="card-thumb-wrap">
            ${coverSrc ? `<img src="${coverSrc}" alt="${escapeHtml(a.name)}" loading="lazy" />` : ""}
            ${dateBadge}
            <div class="card-overlay">
              <div class="card-title">${escapeHtml(a.name)}</div>
              <div class="card-meta">
                <span>${a.volumeCount} 卷</span>
                <span>${a.imageCount.toLocaleString()} 张</span>
              </div>
              <div class="card-split-actions">
                <button class="card-quick-read" data-start-fresh="${a.id}">从头看</button>
                <button class="card-quick-read ${prog ? "resume" : "disabled"}" data-resume-read="${a.id}">续看</button>
              </div>
            </div>
          </div>
        </article>`;
    })
    .join("");

  els.mainContent.innerHTML = `${statsHtml}<div class="card-grid">${cardsHtml}</div>`;
  els.mainContent.querySelectorAll("[data-start-fresh]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      quickReadAuthor(btn.dataset.startFresh, false);
    });
  });
  els.mainContent.querySelectorAll("[data-resume-read]").forEach((btn) => {
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      quickReadAuthor(btn.dataset.resumeRead, true);
    });
  });
  els.mainContent.querySelectorAll("[data-author-id]").forEach((card) => {
    card.addEventListener("click", () => openAuthor(card.dataset.authorId));
  });
}

async function quickReadAuthor(authorId, useResume) {
  const data = await apiGet(`/api/authors/${authorId}`);
  const vols = data.volumes || [];
  if (!vols.length) {
    showToast("该画师暂无图片");
    return;
  }
  if (useResume) {
    const prog = state.progressMap[authorId] || data.progress;
    const targetVol = prog ? vols.find((v) => v.id === prog.volumeId) : null;
    if (targetVol) {
      await openReader(targetVol.id, prog.imageIndex || 0);
      return;
    }
  }
  await openReader(vols[0].id, 0);
}

async function openAuthor(authorId, pushHash = true) {
  const data = await apiGet(`/api/authors/${authorId}`);
  state.view = "author";
  state.currentAuthor = data.author;
  state.currentVolumes = data.volumes || [];
  if (data.progress) {
    state.progressMap[authorId] = data.progress;
  }
  if (pushHash) {
    history.pushState({ view: "author", authorId }, "", `#author=${authorId}`);
  }
  renderAuthorDetail();
}

function renderAuthorDetail() {
  const a = state.currentAuthor;
  if (!a) return;
  els.backBtn.classList.remove("hidden");
  els.searchWrap.classList.add("hidden");
  els.pageTitle.textContent = a.name;
  els.sortBtn.textContent = state.volumeSort === "newest" ? "新卷在前" : "旧卷在前";

  const vols =
    state.volumeSort === "newest" ? [...state.currentVolumes] : [...state.currentVolumes].reverse();
  const prog = state.progressMap[a.id];
  const progVol = prog ? state.currentVolumes.find((v) => v.id === prog.volumeId) : null;
  const firstVol = vols[0];
  const coverSrc = a.coverId ? `/thumb/${a.coverId}` : "";

  const heroHtml = `
    <section class="author-hero">
      <div class="author-hero-bg" style="background-image:url('${coverSrc}')"></div>
      ${coverSrc ? `<img class="author-hero-cover" src="${coverSrc}" alt="${escapeHtml(a.name)}" />` : ""}
      <div class="author-hero-info">
        <h2 class="author-hero-name">${escapeHtml(a.name)}</h2>
        <div class="author-hero-sub">${a.volumeCount} 个年份分卷 · 共 ${a.imageCount.toLocaleString()} 张图片${a.latestDate ? ` · 最新 ${a.latestDate}` : ""}</div>
        <div class="author-hero-actions">
          ${firstVol ? `<button id="startLatestBtn" class="glass-pill-btn primary">从最新卷开始 (${escapeHtml(firstVol.name)})</button>` : ""}
          ${progVol ? `<button id="resumeBtn" class="glass-pill-btn">继续阅读 · ${escapeHtml(progVol.name)} 第 ${(prog.imageIndex || 0) + 1} 张</button>` : ""}
        </div>
      </div>
    </section>`;

  const volsHtml = vols
    .map((v) => {
      const thumb = v.coverId ? `/thumb/${v.coverId}` : "";
      const range =
        v.latestDate && v.earliestDate && v.latestDate !== v.earliestDate
          ? `${v.latestDate} ~ ${v.earliestDate}`
          : v.latestDate || "";
      return `
        <article class="media-card" data-volume-id="${v.id}">
          <div class="card-thumb-wrap">
            ${thumb ? `<img src="${thumb}" alt="${escapeHtml(v.name)}" loading="lazy" />` : ""}
            ${v.latestDate ? `<span class="card-badge-top">${v.latestDate}</span>` : ""}
            <div class="card-overlay">
              <div class="card-title">${escapeHtml(v.name)}</div>
              <div class="card-meta">
                <span>${v.imageCount} 张</span>
                <span>${escapeHtml(range)}</span>
              </div>
            </div>
          </div>
        </article>`;
    })
    .join("");

  els.mainContent.innerHTML = `${heroHtml}<div class="card-grid">${volsHtml}</div>`;

  const startBtn = document.getElementById("startLatestBtn");
  if (startBtn && firstVol) {
    startBtn.addEventListener("click", () => openReader(firstVol.id, 0));
  }
  const resumeBtn = document.getElementById("resumeBtn");
  if (resumeBtn && progVol) {
    resumeBtn.addEventListener("click", () => openReader(progVol.id, prog.imageIndex || 0));
  }
  els.mainContent.querySelectorAll("[data-volume-id]").forEach((card) => {
    card.addEventListener("click", () => openReader(card.dataset.volumeId, 0));
  });
}

async function openReader(volumeId, startIndex = 0, toastMessage = "") {
  const data = await apiGet(`/api/volumes/${volumeId}`);
  state.reader.open = true;
  state.reader.volumeData = data;
  state.reader.pageIndex = Math.max(0, Math.min(startIndex, Math.max(0, data.images.length - 1)));
  state.reader.hudVisible = true;

  els.readerView.classList.remove("hidden");
  els.readerView.setAttribute("aria-hidden", "false");
  document.body.style.overflow = "hidden";

  els.readerAuthorTitle.textContent = data.author.name;
  els.readerVolTitle.textContent = `${data.volume.name} · ${data.images.length} 张`;
  if (!["strip", "paged-ltr", "paged-rtl"].includes(state.reader.mode)) {
    state.reader.mode = "strip";
  }
  els.readerModeSelect.value = state.reader.mode;

  els.readerVolSelect.innerHTML = data.allVolumes
    .map((v) => `<option value="${v.id}" ${v.id === data.volume.id ? "selected" : ""}>${escapeHtml(v.name)} (${v.imageCount})</option>`)
    .join("");

  els.prevVolBtn.disabled = !data.prevVolume;
  els.nextVolBtn.disabled = !data.nextVolume;
  els.prevVolBtn.style.opacity = data.prevVolume ? "1" : "0.4";
  els.nextVolBtn.style.opacity = data.nextVolume ? "1" : "0.4";

  els.readerSlider.min = "1";
  els.readerSlider.max = String(Math.max(1, data.images.length));
  els.readerSlider.value = String(state.reader.pageIndex + 1);

  updateHudVisibility();
  renderReaderStage();
  saveProgress(data.author.id, data.volume.id, state.reader.pageIndex);

  if (toastMessage) showToast(toastMessage);
}

function closeReader() {
  if (state.reader.observer) {
    state.reader.observer.disconnect();
    state.reader.observer = null;
  }
  state.reader.open = false;
  els.readerView.classList.add("hidden");
  els.readerView.setAttribute("aria-hidden", "true");
  els.readerStage.innerHTML = "";
  document.body.style.overflow = "";
  if (state.view === "author") {
    renderAuthorDetail();
  }
}

function updateHudVisibility() {
  els.readerHudTop.classList.toggle("hud-hidden", !state.reader.hudVisible);
  els.readerActionDock.classList.toggle("hud-hidden", !state.reader.hudVisible);
  els.readerHudBottom.classList.toggle("hud-hidden", !state.reader.hudVisible);
}

function getCurrentReaderImage() {
  const data = state.reader.volumeData;
  if (!data || !data.images || !data.images.length) return null;
  return data.images[state.reader.pageIndex] || null;
}

function updateReaderCounter(idx) {
  const data = state.reader.volumeData;
  if (!data || !data.images.length) return;
  const clamped = Math.max(0, Math.min(idx, data.images.length - 1));
  state.reader.pageIndex = clamped;
  const img = data.images[clamped];
  els.readerSlider.value = String(clamped + 1);
  els.readerPageLabel.textContent = `${clamped + 1} / ${data.images.length}`;
  els.readerDateLabel.textContent = img.dateLabel || img.name;
  saveProgress(data.author.id, data.volume.id, clamped);
}

function saveProgress(authorId, volumeId, imageIndex) {
  const payload = { authorId, volumeId, imageIndex, updatedAt: Math.floor(Date.now() / 1000) };
  state.progressMap[authorId] = payload;
  try {
    const local = JSON.parse(localStorage.getItem("pg_progress") || "{}");
    local[authorId] = payload;
    localStorage.setItem("pg_progress", JSON.stringify(local));
  } catch (_) {}
  clearTimeout(state.reader.saveTimer);
  state.reader.saveTimer = setTimeout(() => {
    fetch("/api/progress", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    }).catch(() => {});
  }, 450);
}

function renderReaderStage() {
  if (state.reader.observer) {
    state.reader.observer.disconnect();
    state.reader.observer = null;
  }
  const data = state.reader.volumeData;
  if (!data) return;

  if (state.reader.mode === "strip") {
    renderStripStage(data);
  } else {
    renderPagedStage(data, state.reader.mode === "paged-rtl");
  }
  updateReaderCounter(state.reader.pageIndex);
}

function renderStripStage(data) {
  const images = data.images;
  let lastDate = null;
  const parts = ['<div class="strip-container">'];
  images.forEach((img, idx) => {
    if (img.dateLabel && img.dateLabel !== lastDate) {
      lastDate = img.dateLabel;
      parts.push(`<div class="strip-date-divider">${escapeHtml(img.dateLabel)}</div>`);
    }
    parts.push(`<div class="strip-slot" data-idx="${idx}"><img data-src="/image/${img.id}" alt="${escapeHtml(img.name)}" /></div>`);
  });

  if (data.nextVolume) {
    parts.push(`
      <div id="nextVolBanner" class="next-vol-card">
        <h3>本卷已浏览完毕</h3>
        <p>下一卷：${escapeHtml(data.nextVolume.name)}（共 ${data.nextVolume.imageCount} 张）</p>
        <button class="glass-pill-btn primary">无缝进入下一卷</button>
      </div>`);
  } else {
    parts.push(`<div class="next-vol-card"><h3>已是最后一卷</h3><p>该画师的所有分卷已浏览完毕</p></div>`);
  }
  parts.push("</div>");
  els.readerStage.innerHTML = parts.join("");

  const slots = els.readerStage.querySelectorAll(".strip-slot");
  const io = new IntersectionObserver(
    (entries) => {
      let topVisibleIdx = null;
      entries.forEach((entry) => {
        const slot = entry.target;
        const idx = Number(slot.dataset.idx);
        const imgEl = slot.querySelector("img");
        if (entry.isIntersecting) {
          if (imgEl && !imgEl.getAttribute("src")) {
            imgEl.src = imgEl.dataset.src;
          }
          if (topVisibleIdx === null || idx < topVisibleIdx) {
            topVisibleIdx = idx;
          }
        }
      });
      if (topVisibleIdx !== null) {
        updateReaderCounter(topVisibleIdx);
      }
    },
    { root: els.readerStage, rootMargin: "900px 0px" }
  );

  slots.forEach((s) => io.observe(s));
  state.reader.observer = io;

  const targetSlot = slots[state.reader.pageIndex];
  if (targetSlot) {
    const targetImg = targetSlot.querySelector("img");
    if (targetImg && !targetImg.getAttribute("src")) targetImg.src = targetImg.dataset.src;
    targetSlot.scrollIntoView({ behavior: "auto", block: "start" });
  }

  const nextBanner = document.getElementById("nextVolBanner");
  if (nextBanner && data.nextVolume) {
    nextBanner.addEventListener("click", (e) => {
      e.stopPropagation();
      openReader(data.nextVolume.id, 0, `已进入下一卷 · ${data.nextVolume.name}`);
    });
  }

  els.readerStage.onclick = (e) => {
    if (e.target.closest("#nextVolBanner")) return;
    state.reader.hudVisible = !state.reader.hudVisible;
    updateHudVisibility();
  };
}

function renderPagedStage(data, isRtl = false) {
  els.readerStage.innerHTML = `<div class="paged-stage" id="pagedStage"><img id="pagedImg" alt="" /></div>`;
  const stage = document.getElementById("pagedStage");
  const imgEl = document.getElementById("pagedImg");

  const showPage = (idx) => {
    const cur = data.images[idx];
    if (!cur) return;
    imgEl.src = `/image/${cur.id}`;
    imgEl.alt = cur.name;
    updateReaderCounter(idx);
    // Preload adjacent pages
    [idx + 1, idx + 2, idx + 3, idx - 1].forEach((p) => {
      if (p >= 0 && p < data.images.length) {
        const pre = new Image();
        pre.src = `/image/${data.images[p].id}`;
      }
    });
  };

  const goNext = () => {
    if (state.reader.pageIndex + 1 < data.images.length) {
      showPage(state.reader.pageIndex + 1);
    } else if (data.nextVolume) {
      openReader(data.nextVolume.id, 0, `已进入下一卷 · ${data.nextVolume.name}`);
    } else {
      showToast("已是最后一卷最后一张");
    }
  };

  const goPrev = () => {
    if (state.reader.pageIndex > 0) {
      showPage(state.reader.pageIndex - 1);
    } else if (data.prevVolume) {
      openReader(data.prevVolume.id, data.prevVolume.imageCount - 1, `返回上一卷 · ${data.prevVolume.name}`);
    } else {
      showToast("已是第一张");
    }
  };

  let touchStartX = 0;
  let touchStartY = 0;
  stage.addEventListener("touchstart", (e) => {
    if (e.touches.length === 1) {
      touchStartX = e.touches[0].clientX;
      touchStartY = e.touches[0].clientY;
    }
  });
  stage.addEventListener("touchend", (e) => {
    if (e.changedTouches.length !== 1) return;
    const dx = e.changedTouches[0].clientX - touchStartX;
    const dy = e.changedTouches[0].clientY - touchStartY;
    if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(dy) * 1.2) {
      if (isRtl) {
        if (dx > 0) goNext();
        else goPrev();
      } else {
        if (dx < 0) goNext();
        else goPrev();
      }
    }
  });

  els.readerStage.onclick = (e) => {
    const rect = stage.getBoundingClientRect();
    const ratio = (e.clientX - rect.left) / rect.width;
    if (ratio < 0.28) {
      if (isRtl) goNext();
      else goPrev();
    } else if (ratio > 0.72) {
      if (isRtl) goPrev();
      else goNext();
    } else {
      state.reader.hudVisible = !state.reader.hudVisible;
      updateHudVisibility();
    }
  };

  state.reader._goNext = goNext;
  state.reader._goPrev = goPrev;
  state.reader._showPage = showPage;
  showPage(state.reader.pageIndex);
}

function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

// Event Wiring
els.backBtn.addEventListener("click", () => {
  if (state.view === "author") {
    history.pushState({ view: "authors" }, "", "#");
    renderAuthorsView();
  }
});

els.searchInput.addEventListener("input", (e) => {
  state.search = e.target.value;
  if (state.view === "authors") renderAuthorsView();
});

els.sortBtn.addEventListener("click", () => {
  if (state.view === "authors") {
    state.authorSort = state.authorSort === "latest" ? "name" : "latest";
    renderAuthorsView();
  } else if (state.view === "author") {
    state.volumeSort = state.volumeSort === "newest" ? "oldest" : "newest";
    renderAuthorDetail();
  }
});

els.rescanBtn.addEventListener("click", async () => {
  showToast("正在扫描图库...");
  const res = await fetch("/api/rescan", { method: "POST" }).then((r) => r.json());
  await loadAuthors();
  showToast(`已刷新：${res.authors} 位画师，${res.images} 张图片 (${res.durationMs}ms)`);
});

els.readerCloseBtn.addEventListener("click", closeReader);

els.setCoverBtn.addEventListener("click", async () => {
  const data = state.reader.volumeData;
  const img = getCurrentReaderImage();
  if (!data || !img) return;
  const res = await fetch(`/api/authors/${data.author.id}/cover`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ imageId: img.id }),
  });
  if (res.ok) {
    const targetAuthor = state.authors.find((a) => a.id === data.author.id);
    if (targetAuthor) targetAuthor.coverId = img.id;
    if (state.currentAuthor && state.currentAuthor.id === data.author.id) {
      state.currentAuthor.coverId = img.id;
    }
    showToast("已设为画师封面");
  } else {
    showToast("设置封面失败");
  }
});

els.downloadBtn.addEventListener("click", () => {
  const img = getCurrentReaderImage();
  if (!img) return;
  const a = document.createElement("a");
  a.href = `/image/${img.id}?download=1`;
  a.download = img.name;
  document.body.appendChild(a);
  a.click();
  a.remove();
  showToast(`开始下载 · ${img.name}`);
});

let pendingDeleteImage = null;
els.deleteBtn.addEventListener("click", () => {
  const img = getCurrentReaderImage();
  if (!img) return;
  pendingDeleteImage = img;
  els.deletePreviewImg.src = `/thumb/${img.id}`;
  els.deleteFileName.textContent = img.name;
  els.deleteConfirmModal.classList.remove("hidden");
});

els.cancelDeleteBtn.addEventListener("click", () => {
  pendingDeleteImage = null;
  els.deleteConfirmModal.classList.add("hidden");
});

els.confirmDeleteBtn.addEventListener("click", async () => {
  const img = pendingDeleteImage;
  pendingDeleteImage = null;
  els.deleteConfirmModal.classList.add("hidden");
  if (!img) return;

  const res = await fetch(`/api/images/${img.id}/delete`, { method: "POST" });
  if (!res.ok) {
    showToast("删除失败，请检查目录写权限");
    return;
  }

  const data = state.reader.volumeData;
  const idx = data.images.findIndex((item) => item.id === img.id);
  if (idx !== -1) data.images.splice(idx, 1);

  const aObj = state.authors.find((a) => a.id === data.author.id);
  if (aObj && aObj.imageCount > 0) aObj.imageCount -= 1;

  showToast("已删除图片");
  if (!data.images.length) {
    if (data.nextVolume) {
      await openReader(data.nextVolume.id, 0, `当前卷已空，已进入 · ${data.nextVolume.name}`);
    } else {
      closeReader();
      await loadAuthors();
    }
    return;
  }

  state.reader.pageIndex = Math.min(state.reader.pageIndex, data.images.length - 1);
  els.readerVolTitle.textContent = `${data.volume.name} · ${data.images.length} 张`;
  els.readerSlider.max = String(data.images.length);
  renderReaderStage();
});

els.readerModeSelect.addEventListener("change", (e) => {
  state.reader.mode = e.target.value;
  localStorage.setItem("pg_reader_mode", state.reader.mode);
  renderReaderStage();
});

els.readerVolSelect.addEventListener("change", (e) => {
  openReader(e.target.value, 0);
});

els.prevVolBtn.addEventListener("click", () => {
  const pv = state.reader.volumeData?.prevVolume;
  if (pv) openReader(pv.id, 0, `切换至 · ${pv.name}`);
});

els.nextVolBtn.addEventListener("click", () => {
  const nv = state.reader.volumeData?.nextVolume;
  if (nv) openReader(nv.id, 0, `切换至 · ${nv.name}`);
});

els.readerSlider.addEventListener("input", (e) => {
  const idx = Number(e.target.value) - 1;
  if (state.reader.mode !== "strip" && state.reader._showPage) {
    state.reader._showPage(idx);
  } else {
    const slot = els.readerStage.querySelector(`.strip-slot[data-idx="${idx}"]`);
    if (slot) {
      const img = slot.querySelector("img");
      if (img && !img.getAttribute("src")) img.src = img.dataset.src;
      slot.scrollIntoView({ behavior: "auto", block: "start" });
      updateReaderCounter(idx);
    }
  }
});

window.addEventListener("keydown", (e) => {
  if (!state.reader.open) return;
  if (!["strip", "paged-ltr", "paged-rtl"].includes(state.reader.mode)) {
    state.reader.mode = "strip";
  }
  if (e.key === "Escape") closeReader();
  else if (state.reader.mode !== "strip") {
    const isRtl = state.reader.mode === "paged-rtl";
    if (e.key === "ArrowRight") {
      e.preventDefault();
      isRtl ? state.reader._goPrev?.() : state.reader._goNext?.();
    } else if (e.key === "ArrowLeft") {
      e.preventDefault();
      isRtl ? state.reader._goNext?.() : state.reader._goPrev?.();
    } else if (e.key === " ") {
      e.preventDefault();
      state.reader._goNext?.();
    }
  }
});

window.addEventListener("popstate", () => {
  if (state.reader.open) {
    closeReader();
    return;
  }
  const m = location.hash.match(/^#author=([a-f0-9]+)$/);
  if (m) openAuthor(m[1], false);
  else renderAuthorsView();
});

// Init
loadAuthors().then(() => {
  const m = location.hash.match(/^#author=([a-f0-9]+)$/);
  if (m) openAuthor(m[1], false);
});

// The demo notch. It copies the app's states with sample data. Nothing here leaves the page.
(() => {
  const root = document.getElementById("notch"), say = document.getElementById("say"), term = document.getElementById("term"), port = document.getElementById("port");
  const calm = matchMedia("(prefers-reduced-motion: reduce)"), roomy = matchMedia("(min-width: 1060px)");
  const svg = (body, box = 20) => `<svg viewBox="0 0 ${box} ${box}" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${body}</svg>`;
  const solid = 'fill="currentColor" stroke="none"';
  const icon = {
    meeting: svg(`<rect x="3" y="4" width="14" height="13" rx="3"/><path d="M3.5 8h13M7 2.5V5M13 2.5V5"/>`),
    agents: svg(`<path ${solid} d="M8.5 3c.8 4 2 5.200 6 6-4 .8-5.200 2-6 6-.8-4-2-5.200-6-6 4-.8 5.200-2 6-6ZM15.500 11.500c.4 2 1 2.600 3 3-2 .4-2.600 1-3 3-.4-2-1-2.600-3-3 2-.4 2.600-1 3-3Z"/>`),
    jobs: svg(`<path ${solid} d="M7 3.200c2.600-1 5.400-.6 7.400 1.400l1 1 1.200-.4 1.800 1.800-2.800 2.800-1.800-1.800.3-1.100-1.300-1.200-2.200 1.900L9 6C8.600 4.900 8 4 7 3.200Z"/><path stroke-width="3.400" d="m10 8.500-6 7.300"/>`),
    timer: svg(`<circle cx="10" cy="10.500" r="7"/><path d="M10 10.500 7.500 7M10 3.500v2"/>`),
    servers: svg(`<path ${solid} d="M1.500 11.500 8 5.500l4 3.600 6.500-3L12 13.800 8 10.200Z"/>`),
    music: svg(`<path d="M8 15V4.500l8-1.500v10.500"/><ellipse ${solid} cx="5.900" cy="15" rx="3" ry="2.400"/><ellipse ${solid} cx="13.900" cy="13.500" rx="3" ry="2.400"/>`),
    battery: svg(`<rect x="1.500" y="5.500" width="14" height="9" rx="2.800" stroke-width="1.800"/><rect ${solid} x="3.700" y="7.700" width="7" height="4.600" rx="1"/><path d="M18 9v2"/>`),
    hand: svg(`<path d="M6 11V5.500M9 10V3.500M12 10V4M15 11V6.500M15 11c0 4-1.500 6.500-5 6.500-3 0-4-1.500-6.500-5.500"/>`),
    busy: `<svg class="spin" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-dasharray=".1 3.900" aria-hidden="true"><circle cx="10" cy="10" r="7.500"/></svg>`,
    done: svg(`<path d="m4 11 4 4.500L16 5"/>`), failed: svg(`<path d="m5 5 10 10M15 5 5 15"/>`),
    bolt: svg(`<path ${solid} d="M11.500 1.500 4 11.500h4.700l-.8 7 7.600-10h-4.900Z"/>`),
    box: svg(`<path d="m10 2.500 7 3.500v8l-7 3.500L3 14V6Zm0 7.500 7-4M10 10 3 6m7 4v7.500" stroke-width="2"/>`),
    chevron: svg(`<path d="m12.500 4-6 6 6 6"/>`),
    back: svg(`<path ${solid} d="M10 4.500v11L2 10ZM18 4.500v11L10 10Z"/>`), next: svg(`<path ${solid} d="M10 4.500v11l8-5.500ZM2 4.500v11l8-5.500Z"/>`),
    pause: svg(`<path stroke-width="3.600" d="M7 5v10M13 5v10"/>`), play: svg(`<path ${solid} d="M5 3.500v13l11-6.500Z"/>`),
    video: svg(`<rect ${solid} x="1.500" y="5" width="11" height="10" rx="2.500"/><path ${solid} d="m13.500 9 5-3v8l-5-3Z"/>`),
  };
  const badges = ["meeting", "agents", "jobs", "timer", "servers", "music", "battery"];
  const names = { meeting: "Next meeting", agents: "Agents", jobs: "Jobs", timer: "Timer", servers: "Servers", music: "Music", battery: "Battery" };
  const tilt = [-1.8, 1.200, -1.200, 1.800, -1.500, -1.200, 1.200];
  const minute = 60e3, now = Date.now();
  const clock = (time) => new Date(time).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  const count = (s) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;

  // Sample data. The songs and covers are made up.
  const songs = [["Slow Morning", "The Tin Roofs", "Harmattan", 213, ["#f7c948", "#e8590c", "#3b2a7a"]], ["Night Bus Home", "Adwoa Lane", "Circle, 11pm", 187, ["#63e6be", "#1971c2", "#111b3a"]], ["Paper Boats", "Little Harbour", "Low Tide", 241, ["#ffd8a8", "#f06595", "#5f3dc4"]]];
  const agents = [["shop", "waiting", "Claude needs your permission to use Bash"], ["web", "working", "Working"], ["docs", "done", "Finished"]];
  let jobs = [{ name: "cargo build", where: "engine", running: true, started: now - 80e3 }];
  let servers = [[3000, "web, node"], [5432, "Container"], [8081, "shop, node"]];
  let timer = { length: 1500, left: 1090, running: true }, minutes = 25;
  let song = 0, at = 84, playing = true, battery = 82, meeting = now + 8 * minute;
  let scene = 0;
  let mode = null, pinned = false, sure = null, closing, running, returnTo = null, dragging = false;

  root.innerHTML = `<div class="tips" aria-hidden="true">${badges.map((b) => `<i class="${b}"></i>`).join("")}</div>
    <div class="song" aria-hidden="true"></div>
    <button class="shut" type="button" aria-expanded="false" aria-controls="panel"><span class="hidden">Open the badges</span><span class="wing"></span>
    <svg class="edge" viewBox="0 0 189 36" preserveAspectRatio="none" aria-hidden="true"><path vector-effect="non-scaling-stroke" pathLength="100" d="M1.500 1V23Q1.500 34 12.500 34H176.500Q187.500 34 187.500 23V1"/></svg></button>
    <div class="panel" id="panel"><div class="clip"></div><div class="slot"></div></div>`;
  const $ = (q) => root.querySelector(q);
  const shut = $(".shut"), panel = $(".panel"), clip = $(".clip"), hang = $(".song"), tips = $(".tips");

  const art = (size, radius) => { const [a, b, c] = songs[song][4], id = `g${size}`; return `<svg class="art" width="${size}" height="${size}" style="width:${size}px;height:${size}px;border-radius:${radius}px" viewBox="0 0 60 60" aria-hidden="true"><defs><linearGradient id="${id}" x2="0" y2="1"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient></defs><path fill="url(#${id})" d="M0 0h60v60H0z"/><circle cx="38" cy="27" r="11" fill="#fff" opacity=".85"/><path fill="${c}" d="M0 40q15-12 30-3t30-4v27H0z"/></svg>`; };
  const pill = (text, act, small, label) => `<button type="button" class="pill${small ? " s" : ""}" data-act="${act}"${label ? ` aria-label="${label}"` : ""}>${text}</button>`;
  const slider = () => `<span class="squig"><svg aria-hidden="true"><path class="rest"/><path class="played"/><path class="head" style="stroke-width:4"/></svg><input type="range" min="0" max="${songs[song][3]}" step="1" value="${Math.floor(at)}" aria-label="Position in song"></span>`;
  const controls = (small, end) => `<div class="ctl">${pill(icon.back, "back", small, "Previous song")}${pill(playing ? icon.pause : icon.play, "toggle", small, playing ? "Pause" : "Play")}${pill(icon.next, "next", small, "Next song")}<span>${end}</span></div>`;
  const place = () => `${count(at)} of ${count(songs[song][3])}`;
  const away = () => Math.max(0, Math.ceil((meeting - Date.now()) / minute));
  const row = (pic, title, sub, buttons) => `<div class="row">${icon[pic]}<div><b>${title}</b>${sub}</div><span>${buttons}</span></div>`;
  const waiting = () => agents.filter((a) => a[1] === "waiting").length;

  const face = {
    meeting: () => [away() ? `${away()} min` : "Now", "Design review"],
    agents: () => waiting() ? [`${waiting()} waiting`, "shop"] : ["2 busy", "web"],
    jobs: () => jobs[0] ? [jobs[0].running ? "Running" : jobs[0].code ? "Failed" : "Passed", jobs[0].name] : ["Jobs", "None yet"],
    timer: () => timer ? [count(timer.left), timer.running ? "" : "Paused"] : ["Timer", "Start one"],
    servers: () => servers.length ? [`${servers.length} up`, servers.slice(0, 2).map((s) => ":" + s[0]).join(" ")] : ["Servers", "None running"],
    battery: () => [`${battery}%`, left()],
  };
  const left = () => battery > 20 ? "5h 12m left" : "1h 9m left";

  const detail = {
    meeting: () => `<p class="big1">Design review</p><p style="font-size:14px;margin:6px 0 14px">${clock(meeting)} to ${clock(meeting + 30 * minute)}</p><p>${clock(meeting + 142 * minute)} &nbsp; Planning</p><p style="margin-top:14px">${pill(icon.video + "Join", "join")}</p>`,
    agents: () => `<div class="rows">${agents.map((a) => row({ waiting: "hand", working: "busy", done: "done" }[a[1]], a[0], a[2], pill("Go", "go", true, `Go to ${a[0]}`))).join("")}</div>`,
    jobs: () => jobs.length ? `<div class="rows">${jobs.map((j) => row(j.running ? "busy" : j.code ? "failed" : "done", j.name, j.running ? `${j.where}, started ${clock(j.started)}` : `${j.where}, ${j.code ? "failed with 1" : "passed"} in ${j.took}s`, pill("Go", "go", true, `Go to ${j.name}`))).join("")}</div>${jobs.some((j) => !j.running) ? `<p style="margin-top:14px">${pill("Clear finished", "clear")}</p>` : ""}`
      : `<p class="big1">Put notch before a command</p><p style="margin-top:10px">Try notch cargo build. You&rsquo;ll see here when it passes or fails.</p>`,
    timer: () => timer ? `<div class="clock"><b data-left>${count(timer.left)}</b><span>${pill(timer.running ? "Pause" : "Resume", "hold")}${pill("Stop", "end")}</span></div>`
      : `<div class="clock"><b>${minutes}m</b><span>${pill("−", "less", false, "Five minutes less")}${pill("Start", "start")}${pill("+", "more", false, "Five minutes more")}</span></div>`,
    servers: () => servers.length ? `<div class="rows">${servers.map(([port, what]) => row(what === "Container" ? "box" : "bolt", ":" + port, what, what === "Container" ? pill("Copy", "copy", true, `Copy the address of port ${port}`) : pill(sure === port ? "Really stop?" : "Stop", "stop:" + port, true, `${sure === port ? "Really stop" : "Stop"} port ${port}`) + pill("Open", "visit", true, `Open port ${port}`))).join("")}</div>`
      : `<p class="big1">Nothing running</p><p style="margin-top:10px">Dev servers you start show up here with their port.</p>`,
    music: () => { const s = songs[song]; return `<div class="song-top">${art(84, 15)}<div><b>${s[0]}</b><p>${s[1]}</p><p>${s[2]}</p></div></div>${slider()}${controls(false, `<span data-place>${place()}</span>`)}`; },
    battery: () => `<div class="clock"><b class="light">${battery}%</b><span>${left()}</span></div>`,
  };

  const home = () => {
    const busy = agents.filter((a) => a[1] === "working").length + jobs.filter((j) => j.running).length, s = songs[song];
    const line = waiting() ? "An agent needs you" : `${busy} thing${busy === 1 ? "" : "s"} running`;
    return `<div class="top"><span>${line}</span></div><div class="grid"><div class="card mus music" style="--tilt:-1.200deg"><button type="button" class="now" data-act="show:music">${art(58, 12)}<span style="white-space:normal"><b>${s[0]}</b>${s[1]}</span></button>${slider()}${controls(true, "06")}</div>
      <div class="small">${badges.filter((b) => b !== "music").map((b) => { const i = badges.indexOf(b), [t, sub] = face[b](); return `<button type="button" class="card ${b}" style="--tilt:${tilt[i]}deg" data-act="show:${b}"><span class="hidden">${names[b]}: </span>${icon[b]}<b${b === "timer" && timer ? " data-left" : ""}>${t}</b> <span>${sub}</span> <em aria-hidden="true">0${i + 1}</em></button>`; }).join("")}</div></div>`;
  };

  function draw(hint) {
    const kind = mode?.alert ? "alert" : mode;
    shut.setAttribute("aria-expanded", !!mode); shut.tabIndex = mode ? -1 : 0;
    const wing = innerWidth < 800 ? null : waiting() ? ["agents", waiting()] : away() <= 10 ? ["meeting", away() ? away() + "m" : "Now"] : null;
    shut.classList.toggle("wide", !!wing);
    $(".wing").innerHTML = wing ? `<i class="${wing[0]}">${icon[wing[0]]}</i><span aria-hidden="true">${wing[1]}</span>` : "";
    const hangs = playing && !mode && (scene === 0 || scene === 4);
    hang.innerHTML = `${art(24, 7)}<span>${songs[song][0]}</span><div class="bars">${"<i></i>".repeat(4)}</div>`;
    hang.classList.toggle("up", !hangs); tips.classList.toggle("low", hangs);
    const on = { meeting: away() <= 10, agents: agents.some((a) => a[1] !== "done"), jobs: jobs.some((j) => j.running), timer: timer?.running, music: playing, battery: battery <= 20 };
    badges.forEach((b, i) => tips.children[i].classList.toggle("on", !!on[b]));
    edge();
    if (!mode) { panel.className = "panel"; panel.style.setProperty("--w", "var(--nw)"); panel.style.setProperty("--h", "32px"); panel.inert = true; return; }

    const held = panel.contains(document.activeElement) ? document.activeElement.dataset.act : null;
    const w = Math.min(kind === "home" ? 754 : 440, innerWidth - 24);
    panel.inert = false;
    panel.className = `panel open ${kind === "alert" ? mode.alert : kind}`;
    if (kind === "home") panel.style.removeProperty("--c");
    panel.style.setProperty("--w", w + "px");
    clip.innerHTML = `<div class="in${kind === "alert" ? " alert" : ""}">${kind === "home" ? home() : kind === "alert" ? `<div><b>${mode.title}</b>${mode.sub}</div>${mode.button ?? ""}`
      : `<div class="top"><button type="button" data-act="home">${icon.chevron}Badges</button><span>${names[kind]}</span></div>${detail[kind]()}${hint ? `<p class="hint">${hint}</p>` : ""}`}</div>`;
    panel.style.setProperty("--h", clip.firstChild.offsetHeight + "px");
    squiggle();
    if (held) (panel.querySelector(`[data-act="${held}"]`) ?? panel.querySelector("button"))?.focus({ preventScroll: true });
  }

  function show(next, options = {}) {
    clearTimeout(closing);
    if (next !== mode) sure = null;
    const inside = panel.contains(document.activeElement);
    mode = next; pinned = !!options.pinned;
    draw(options.hint);
    if (!next) { if (inside) (returnTo ?? shut).focus({ preventScroll: true }); returnTo = null; }
    else if (options.focus) panel.querySelector(next === "home" ? ".small button" : "button")?.focus({ preventScroll: true });
  }
  const settle = () => { scenes[scene].rest(); };
  function alertFor(badge, title, sub, button) {
    show({ alert: badge, title, sub, button }, { pinned: true });
    say.textContent = `${names[badge]}: ${title}. ${sub}`;
  }

  const acts = {
    home: () => show("home", { pinned, focus: true }),
    go: () => show(mode?.alert ?? mode, { pinned, hint: "In the app, this brings that terminal to the front." }),
    join: () => show("meeting", { pinned, hint: "In the app, this opens the call." }),
    visit: () => show("servers", { pinned, hint: "In the app, this opens the page in your browser." }),
    copy: () => show("servers", { pinned, hint: "In the app, this copies localhost:5432." }),
    toggle: () => { playing = !playing; draw(); }, back: () => skip(at > 3 ? 0 : -1), next: () => skip(1),
    clear: () => { jobs = jobs.filter((j) => j.running); draw(); },
    hold: () => { timer.running = !timer.running; draw(); }, end: () => { timer = null; draw(); },
    start: () => { timer = { length: minutes * 60, left: minutes * 60, running: true }; draw(); },
    less: () => { minutes = Math.max(5, minutes - 5); draw(); }, more: () => { minutes = Math.min(180, minutes + 5); draw(); },
  };
  function skip(by) { song = (song + by + songs.length) % songs.length; at = 0; draw(); }

  root.addEventListener("click", (event) => {
    if (event.target.closest(".shut, .song")) return show("home", { pinned: true, focus: event.detail === 0 });
    const act = event.target.closest("[data-act]")?.dataset.act;
    if (!act) return;
    const [verb, what] = act.split(":");
    if (verb === "show") return show(what, { pinned, focus: true });
    if (verb === "stop") { const port = +what; if (sure === port) { servers = servers.filter((s) => s[0] !== port); sure = null; if (port === 3000) freed(); } else sure = port; return draw(); }
    acts[verb]?.();
  });
  root.addEventListener("input", (event) => { dragging = true; at = +event.target.value; tick(); squiggle(); });
  root.addEventListener("change", () => { dragging = false; });

  // Pointing at the notch opens it, and leaving closes it a moment later, as in the app.
  let opening;
  for (const part of [shut, hang]) part.addEventListener("pointerenter", (e) => { if (e.pointerType === "mouse") opening = setTimeout(() => mode || show("home"), 120); });
  for (const part of [shut, hang]) part.addEventListener("pointerleave", () => clearTimeout(opening));
  panel.addEventListener("pointerenter", () => { clearTimeout(closing); pinned = false; });
  panel.addEventListener("pointerleave", (e) => { if (e.pointerType === "mouse" && mode && !dragging) closing = setTimeout(settle, mode.alert ? 2000 : 450); });
  document.addEventListener("pointerdown", (e) => { if (mode && !root.contains(e.target) && !e.target.closest("[data-run]")) settle(); });
  addEventListener("resize", () => draw());
  addEventListener("keydown", (e) => {
    if (e.ctrlKey && e.altKey && e.code === "KeyN") { e.preventDefault(); if (mode) return show(null); returnTo = document.activeElement === document.body ? null : document.activeElement; return show("home", { pinned: true, focus: true }); }
    if (!mode || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === "Escape") { e.preventDefault(); return mode !== "home" && !mode.alert ? show("home", { pinned, focus: panel.contains(document.activeElement) }) : show(null); }
    const pick = badges[+e.key - 1];
    if (pick) show(pick, { pinned: true, focus: true });
  });

  // One working day. Each scene sets up its sample data, then says what the notch does.
  const line = (text, kind = "") => `<span class="${kind}">${text}</span>`;
  let later = [];
  const after = (ms, run) => later.push(setTimeout(run, calm.matches ? 0 : ms));
  const ask = (on) => { agents[0] = on ? ["shop", "waiting", "Claude needs your permission to use Bash"] : ["shop", "working", "Working"]; };
  function test(code) {
    const job = { name: "npm test", where: "web", running: true, started: Date.now(), code, took: 38 };
    jobs = [job, { name: "cargo build", where: "engine", running: true, started: Date.now() - 80e3 }];
    term.innerHTML = `${line("$")} notch npm test\n${line("running 48 tests")}`;
    show(null);
    after(1500, () => {
      job.running = false;
      term.innerHTML += code ? `\n${line("✗ a settled payment is reversed once", "bad")}\n47 passed, 1 failed in 38s\n${line("$")} ` : `\n${line("✓ all 48 passed in 38s", "good")}\n${line("$")} `;
      jobDone(job);
    });
  }
  const jobDone = (job) => alertFor("jobs", job.code ? "Failed" : "Passed", "npm test in web, 38s", pill("Go to terminal", "go"));
  const freed = () => { document.getElementById("port").innerHTML = `${line("$")} npm run dev\n${line("ready on http://localhost:3000", "good")}`; };
  const alerts = {
    meeting: () => alertFor("meeting", "In 10 min", "Design review", pill("Join", "join")),
    agents: () => alertFor("agents", "Needs you", "shop: Claude needs your permission to use Bash", pill("Go to terminal", "go")),
    battery: () => alertFor("battery", "20% left", "Time to plug in"),
  };
  const quiet = () => show(null);
  const scenes = [
    { set: () => { ask(true); meeting = Date.now() + 8 * minute; }, rest: () => roomy.matches ? show("home", { pinned: true }) : quiet() },
    { set: () => { meeting = Date.now() + 10 * minute - 1000; }, rest: alerts.meeting },
    { set: () => test(1), rest: () => { const job = jobs.find((j) => j.name === "npm test"); if (job && !job.running) jobDone(job); else quiet(); }, slow: true },
    { set: () => ask(true), rest: alerts.agents },
    { set: () => { playing = true; timer ??= { length: 1500, left: 1090, running: true }; }, rest: quiet },
    { set: () => { servers = [[3000, "old-shop, node"], [5432, "Container"], [8081, "shop, node"]]; port.innerHTML = `${line("$")} npm run dev\n${line("Error: listen EADDRINUSE", "bad")}\naddress already in use :::3000`; }, rest: () => { show("servers", { pinned: true }); say.textContent = "Servers is open in the notch."; } },
    { set: () => { battery = 20; }, rest: alerts.battery },
    { set: () => {}, rest: quiet }, // Past the day: the guide.
  ];
  const day = document.querySelector(".day"), parts = [...day.querySelectorAll(".scene")], face2 = document.getElementById("clock"), hours = day.querySelector(".hours"), bar = document.querySelector(".bar");
  document.getElementById("day").textContent = new Date().toLocaleDateString([], { weekday: "short" });
  hours.innerHTML = parts.map((p, i) => `<a href="#top" data-hour="${i}" aria-label="${p.dataset.time}, ${p.querySelector("h1, h2").textContent}">${p.dataset.time}</a>`).join("");
  const step = () => (day.offsetHeight - innerHeight) / (parts.length - .4);
  hours.addEventListener("click", (e) => { const i = e.target.closest("[data-hour]")?.dataset.hour; if (i) { e.preventDefault(); scrollTo({ top: i * step() + (+i ? step() * .4 : 0) }); } });

  let spinning, shown = 581;
  const past = (time) => { const [h, m] = time.split(":").map(Number); return (h < 9 ? h + 12 : h) * 60 + m; };
  function turnTo(goal) { // The menu bar clock runs forward to the next time.
    cancelAnimationFrame(spinning);
    const from = shown, start = performance.now();
    const go = (t) => { const k = calm.matches ? 1 : Math.min(1, Math.max(0, (t - start) / 700)); shown = Math.round(from + (goal - from) * (1 - (1 - k) ** 3)); face2.textContent = `${((Math.floor(shown / 60) + 11) % 12) + 1}:${String(shown % 60).padStart(2, "0")}`; if (k < 1) spinning = requestAnimationFrame(go); };
    go(start);
  }
  function enter(i) {
    scene = i; later.forEach(clearTimeout); later = []; clearTimeout(closing); sure = null;
    parts.forEach((p, n) => p.classList.toggle("now", n === Math.min(i, parts.length - 1)));
    hours.classList.toggle("off", i >= parts.length);
    hours.querySelectorAll("a").forEach((a, n) => n === i ? a.setAttribute("aria-current", "true") : a.removeAttribute("aria-current"));
    document.body.style.setProperty("--wall", `var(--w${i})`);
    document.body.style.setProperty("--on", i >= 6 ? "#f5f5f7" : "");
    battery = i >= 6 ? 20 : 82; ask(false); meeting = Date.now() + 95 * minute;
    if (i < parts.length) turnTo(past(parts[i].dataset.time));
    scenes[i].set();
    if (scenes[i].slow) return;
    if (i && i < 7) { show(null); after(420, settle); } else settle();
  }
  function where() {
    const end = day.offsetTop + day.offsetHeight;
    bar.classList.toggle("solid", scrollY > end - 40);
    bar.style.color = scrollY > end - 40 ? "var(--text)" : "";
    if (scrollY > end - innerHeight * .75) return parts.length;
    return Math.max(0, Math.min(parts.length - 1, Math.floor(scrollY / step())));
  }
  addEventListener("scroll", () => { const i = where(); if (i !== scene) enter(i); }, { passive: true });
  document.addEventListener("click", (e) => { const again = e.target.closest("[data-run]"); if (!again) return; later.forEach(clearTimeout); const fixed = again.dataset.run === "0"; test(fixed ? 0 : 1); again.dataset.run = fixed ? "1" : "0"; again.textContent = fixed ? "Break it again" : "Run it again, fixed"; });

  // Moving parts.
  function edge() { const path = $(".edge path"), part = timer ? (timer.left / timer.length) * 100 : 0; path.style.strokeDasharray = `${part} 200`; path.style.opacity = !part ? 0 : timer.running ? 1 : .5; }
  function tick() {
    for (const el of root.querySelectorAll("[data-left]")) if (timer) el.textContent = count(timer.left);
    const el = $("[data-place]"); if (el) el.textContent = place();
    const input = $(".squig input"); if (input) { if (!dragging) input.value = Math.floor(at); input.setAttribute("aria-valuetext", place()); }
  }
  setInterval(() => {
    if (timer?.running && (timer.left = Math.max(0, timer.left - 1)) === 0) { const done = timer.length / 60; timer = null; alertFor("timer", "Time's up", `${done} minutes done`, pill("Start another", "show:timer")); }
    if (playing && !dragging && ++at >= songs[song][3]) { song = (song + 1) % songs.length; at = 0; if (!mode?.alert) draw(); }
    edge(); tick(); if (calm.matches) squiggle();
  }, 1000);
  function squiggle(time = 0) {
    const box = $(".squig svg"); if (!box || !mode) return;
    const w = box.clientWidth, head = 2 + (w - 4) * (at / songs[song][3]), high = playing && !dragging ? 3.500 : 0, drift = calm.matches ? 0 : ((time / 1400) % 1) * 20;
    let d = ""; for (let x = 2; x <= Math.max(2, head - 5); x++) d += `${d ? "L" : "M"}${x} ${(10 + Math.sin(((x - drift) / 20) * 2 * Math.PI) * high * Math.min(1, (x - 2) / 8, Math.max(0, head - 5 - x) / 8)).toFixed(2)}`;
    const [rest, played, handle] = box.children;
    rest.setAttribute("d", `M${Math.min(head + 6, w - 2)} 10H${w - 2}`); played.setAttribute("d", d); handle.setAttribute("d", `M${head} 5V15`);
  }
  (function frame(time) { if (mode && playing && !calm.matches) squiggle(time); requestAnimationFrame(frame); })(0);

  enter(where());
})();

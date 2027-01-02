(function (global) {
    var U = global.PluuuUtil;
    var Api = global.PluuuApi;
    var Nav = global.PluuuNav;
    var Keyboard = global.PluuuKeyboard;
    var Player = global.PluuuPlayer;

    var state = {
        client: null,
        serverName: "",
        view: "login",
        stack: [],
        settings: U.loadJson("pluuu.settings", {
            audioLanguage: "de",
            subtitleLanguage: "",
            skipMode: "button",
            style: "cartoon",
            playsNext: true
        }),
        login: { address: "https://demo.jellyfin.org/stable", user: "", password: "", server: null, code: "", secret: "", qcTimer: null },
        home: { rows: [], libraries: [] },
        library: null,
        detail: null,
        search: { term: "", results: [] },
        playing: null,
        playerUi: { overlay: true, skip: null, next: null, subtitle: "", time: { current: 0, duration: 0, paused: false } }
    };

    var root = document.getElementById("app");

    function toast(text) {
        var node = U.el("div", { className: "toast", text: text });
        document.body.appendChild(node);
        setTimeout(function () { if (node.parentNode) node.parentNode.removeChild(node); }, 2800);
    }

    function saveSession() {
        if (!state.client || !state.client.credentials) return;
        U.saveJson("pluuu.session", {
            baseUrl: state.client.baseUrl,
            credentials: state.client.credentials,
            serverName: state.serverName
        });
    }

    function applyStyle() {
        document.body.classList.toggle("dark", state.settings.style === "dark");
        U.saveJson("pluuu.settings", state.settings);
    }

    function setView(view, push) {
        if (push && state.view !== "player") state.stack.push({ view: state.view, library: state.library, detail: state.detail });
        state.view = view;
        render();
    }

    function goBack() {
        if (Keyboard.handleBack()) return true;
        if (state.view === "player") {
            closePlayer();
            return true;
        }
        if (state.stack.length) {
            var prev = state.stack.pop();
            state.view = prev.view;
            state.library = prev.library;
            state.detail = prev.detail;
            render();
            return true;
        }
        return false;
    }

    function posterCard(item, wide) {
        var ratio = U.progressRatio(item);
        var img = state.client.imageUrl(item, wide ? "Thumb" : "Primary", wide ? 640 : 360);
        var btn = U.el("button", { className: "row-item" + (wide ? " wide" : ""), "data-focus": "1" });
        btn.setAttribute("data-card", "1");
        if (img) btn.appendChild(U.el("img", { className: wide ? "thumb" : "poster", src: img, alt: "" }));
        else btn.appendChild(U.el("div", { className: wide ? "thumb" : "poster" }));
        var body = U.el("div", { className: "card-body" }, [
            U.el("div", { className: "card-title", text: item.Type === "Episode" ? (item.SeriesName || item.Name) : item.Name }),
            U.el("div", { className: "card-sub", text: item.Type === "Episode" ? ("S" + (item.ParentIndexNumber || "?") + "E" + (item.IndexNumber || "?") + " · " + (item.Name || "")) : (item.ProductionYear || item.Type || "") })
        ]);
        if (ratio > 0.02) {
            var bar = U.el("div", { className: "progress" });
            bar.appendChild(U.el("span", { style: "width:" + Math.round(ratio * 100) + "%" }));
            body.appendChild(bar);
        }
        btn.appendChild(body);
        btn.addEventListener("click", function () { openItem(item); });
        return btn;
    }

    function shelf(title, items, wide) {
        if (!items || !items.length) return null;
        var wrap = U.el("section", { className: "shelf" });
        wrap.appendChild(U.el("h2", { text: title }));
        var row = U.el("div", { className: "row" });
        items.forEach(function (item) { row.appendChild(posterCard(item, wide)); });
        wrap.appendChild(row);
        return wrap;
    }

    function topbar() {
        var bar = U.el("div", { className: "topbar" }, [
            U.el("img", { className: "logo", src: "img/logo.png", alt: "Pluuu" }),
            U.el("div", { className: "brand", text: "Pluuu Player" })
        ]);
        var tabs = U.el("div", { className: "tabs" });
        [["home", "Start"], ["libraries", "Mediathek"], ["search", "Suche"], ["settings", "Einstellungen"]].forEach(function (pair) {
            var btn = U.el("button", {
                className: "tab" + (state.view === pair[0] ? " active" : ""),
                "data-focus": "1",
                text: pair[1]
            });
            btn.addEventListener("click", function () {
                state.stack = [];
                if (pair[0] === "home") loadHome();
                else setView(pair[0]);
            });
            tabs.appendChild(btn);
        });
        bar.appendChild(tabs);
        return bar;
    }

    function screen(children) {
        var node = U.el("div", { className: "screen" });
        (children || []).forEach(function (child) { if (child) node.appendChild(child); });
        return node;
    }

    function renderLogin() {
        var box = U.el("div", { className: "login-box" });
        box.appendChild(U.el("div", { className: "hero" }, [
            U.el("img", { className: "logo", src: "img/logo.png", alt: "" }),
            U.el("div", {}, [
                U.el("h1", { text: "Pluuu Player" }),
                U.el("div", { className: "muted", text: "Jellyfin auf dem Samsung-Fernseher" })
            ])
        ]));
        function field(label, value, key, password) {
            var wrap = U.el("div", { className: "field" });
            wrap.appendChild(U.el("label", { text: label }));
            var shown = password && value ? value.replace(/./g, "•") : (value || "Tippe OK zum Eingeben");
            var btn = U.el("button", { className: "value", "data-focus": "1", text: shown });
            if (key === "address" || (key === "user" && state.login.server)) btn.setAttribute("data-focus-start", "1");
            btn.addEventListener("click", function () {
                Keyboard.open({
                    title: label,
                    value: value,
                    password: password,
                    onDone: function (next) {
                        state.login[key] = next;
                        render();
                    }
                });
            });
            wrap.appendChild(btn);
            return wrap;
        }
        if (!state.login.server) {
            box.appendChild(field("Serveradresse", state.login.address, "address"));
            var connect = U.el("button", { className: "btn primary", "data-focus": "1", text: "Server verbinden" });
            connect.addEventListener("click", connectServer);
            box.appendChild(connect);
        } else {
            box.appendChild(U.el("div", { className: "muted", text: "Verbunden mit " + (state.login.server.info.ServerName || "Jellyfin") }));
            if (state.login.code) {
                box.appendChild(U.el("div", { className: "muted", text: "Quick Connect: Code in Jellyfin eingeben" }));
                box.appendChild(U.el("div", { className: "qc-code", text: state.login.code }));
            }
            box.appendChild(field("Benutzername", state.login.user, "user"));
            box.appendChild(field("Passwort", state.login.password, "password", true));
            var actions = U.el("div", { className: "row-actions" });
            var sign = U.el("button", { className: "btn primary", "data-focus": "1", text: "Anmelden" });
            sign.addEventListener("click", signInPassword);
            var other = U.el("button", { className: "btn", "data-focus": "1", text: "Anderer Server" });
            other.addEventListener("click", function () {
                stopQuickConnect();
                state.login.server = null;
                state.login.code = "";
                render();
            });
            actions.appendChild(sign);
            actions.appendChild(other);
            box.appendChild(actions);
        }
        if (state.login.error) box.appendChild(U.el("div", { className: "error", text: state.login.error }));
        root.innerHTML = "";
        root.appendChild(screen([box]));
        Nav.focusFirst();
    }

    function connectServer() {
        state.login.error = "";
        renderBusy("Suche Server …");
        Api.discover(state.login.address).then(function (found) {
            state.login.server = found;
            state.serverName = found.info.ServerName || "Jellyfin";
            return found.client.quickConnectEnabled().then(function (enabled) {
                render();
                if (enabled) startQuickConnect();
            });
        }).catch(function (err) {
            state.login.error = err.message;
            render();
        });
    }

    function startQuickConnect() {
        stopQuickConnect();
        var client = state.login.server.client;
        client.startQuickConnect().then(function (qc) {
            state.login.code = qc.Code;
            state.login.secret = qc.Secret;
            render();
            state.login.qcTimer = setInterval(function () {
                client.quickConnectState(state.login.secret).then(function (status) {
                    if (status && status.Authenticated) {
                        stopQuickConnect();
                        client.signInQuickConnect(state.login.secret).then(afterLogin).catch(function (err) {
                            state.login.error = err.message;
                            render();
                        });
                    }
                }).catch(function () {});
            }, 3000);
        }).catch(function () {});
    }

    function stopQuickConnect() {
        clearInterval(state.login.qcTimer);
        state.login.qcTimer = null;
    }

    function signInPassword() {
        var client = state.login.server.client;
        renderBusy("Melde an …");
        client.signIn(state.login.user, state.login.password).then(afterLogin).catch(function (err) {
            state.login.error = err.message;
            render();
        });
    }

    function afterLogin(client) {
        stopQuickConnect();
        state.client = client;
        saveSession();
        loadHome();
    }

    function renderBusy(text) {
        root.innerHTML = "";
        var node = screen([]);
        node.appendChild(U.el("div", { className: "busy", text: text || "Laden …" }));
        root.appendChild(node);
    }

    function isVideoLibrary(lib) {
        var type = lib.CollectionType || "";
        return ["", "unknown", "movies", "tvshows", "homevideos", "musicvideos", "boxsets", "folders"].indexOf(type) !== -1;
    }

    function isAnimeLibrary(lib) {
        return /anime/i.test(lib.Name || "");
    }

    function loadHome() {
        state.view = "home";
        renderBusy("Lade Startseite …");
        Promise.all([
            state.client.resumeItems(),
            state.client.nextUp(),
            state.client.libraries()
        ]).then(function (parts) {
            var libraries = parts[2].filter(isVideoLibrary);
            state.home.libraries = libraries;
            var rows = [];
            if (parts[0].length) rows.push({ title: "Weiter geht's!", items: parts[0], wide: true });
            if (parts[1].length) rows.push({ title: "Gleich dran!", items: parts[1], wide: true });
            return Promise.all(libraries.map(function (lib) {
                return state.client.latest(lib.Id).then(function (items) {
                    return { title: "Frisch: " + lib.Name, items: items, wide: false };
                }, function () { return { title: lib.Name, items: [], wide: false }; });
            })).then(function (latest) {
                state.home.rows = rows.concat(latest.filter(function (row) { return row.items.length; }));
                render();
            });
        }).catch(function (err) {
            if (err.isUnauthorized) return logout();
            state.home.error = err.message;
            render();
        });
    }

    function renderHome() {
        var page = U.el("div", { className: "page" });
        if (state.home.error) page.appendChild(U.el("div", { className: "error", text: state.home.error }));
        if (!state.home.rows.length) page.appendChild(U.el("div", { className: "muted", text: "Auf dem Server gibt es noch keine Filme oder Serien." }));
        var firstCard = true;
        state.home.rows.forEach(function (row) {
            var node = shelf(row.title, row.items, row.wide);
            if (!node) return;
            if (firstCard) {
                var card = node.querySelector(".row-item");
                if (card) card.setAttribute("data-focus-start", "1");
                firstCard = false;
            }
            page.appendChild(node);
        });
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function renderLibraries() {
        var page = U.el("div", { className: "page" });
        page.appendChild(U.el("h1", { text: "Mediathek" }));
        var grid = U.el("div", { className: "grid" });
        var libs = state.home.libraries.slice();
        var movies = libs.filter(function (lib) { return lib.CollectionType === "movies"; });
        var series = libs.filter(function (lib) { return lib.CollectionType === "tvshows" && !isAnimeLibrary(lib); });
        var anime = libs.filter(isAnimeLibrary);
        function addGroup(title, list) {
            list.forEach(function (lib) {
                var btn = U.el("button", { className: "btn library-tile", "data-focus": "1", text: title + ": " + lib.Name });
                btn.addEventListener("click", function () { openLibrary(lib); });
                grid.appendChild(btn);
            });
        }
        addGroup("Filme", movies);
        addGroup("Serien", series);
        addGroup("Anime", anime);
        var firstLib = grid.querySelector("button");
        if (firstLib) firstLib.setAttribute("data-focus-start", "1");
        libs.filter(function (lib) {
            return movies.indexOf(lib) === -1 && series.indexOf(lib) === -1 && anime.indexOf(lib) === -1;
        }).forEach(function (lib) {
            var btn = U.el("button", { className: "btn library-tile", "data-focus": "1", text: lib.Name });
            btn.addEventListener("click", function () { openLibrary(lib); });
            grid.appendChild(btn);
        });
        page.appendChild(grid);
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function openLibrary(lib) {
        state.library = { info: lib, items: [], start: 0, total: 0 };
        setView("library", true);
        loadLibraryPage(true);
    }

    function loadLibraryPage(reset) {
        var types = [];
        if (state.library.info.CollectionType === "movies") types = ["Movie"];
        if (state.library.info.CollectionType === "tvshows") types = ["Series"];
        if (reset) {
            state.library.items = [];
            state.library.start = 0;
            renderBusy("Lade " + state.library.info.Name + " …");
        }
        state.client.items({
            parentId: state.library.info.Id,
            types: types,
            startIndex: state.library.start,
            limit: 60
        }).then(function (page) {
            var items = (page && page.Items) || [];
            if (!items.length && types.length) {
                return state.client.items({ parentId: state.library.info.Id, recursive: false, startIndex: state.library.start, limit: 60 }).then(function (fallback) {
                    page = fallback;
                    items = (fallback && fallback.Items) || [];
                    finish();
                });
            }
            finish();
            function finish() {
                state.library.items = state.library.items.concat(items);
                state.library.total = page.TotalRecordCount || state.library.items.length;
                state.library.start = state.library.items.length;
                render();
            }
        }).catch(function (err) {
            toast(err.message);
            render();
        });
    }

    function renderLibrary() {
        var page = U.el("div", { className: "page" });
        page.appendChild(U.el("h1", { text: state.library.info.Name }));
        var grid = U.el("div", { className: "grid" });
        state.library.items.forEach(function (item, index) {
            var card = posterCard(item, false);
            if (index === 0) card.setAttribute("data-focus-start", "1");
            grid.appendChild(card);
        });
        page.appendChild(grid);
        if (state.library.items.length < state.library.total) {
            var more = U.el("button", { className: "btn", "data-focus": "1", text: "Mehr laden" });
            more.addEventListener("click", function () { loadLibraryPage(false); });
            page.appendChild(more);
        }
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function openItem(item) {
        if (item.Type === "Series") return openSeries(item);
        renderBusy("Lade Titel …");
        state.client.item(item.Id).then(function (full) {
            state.detail = { item: full, similar: [] };
            setView("detail", true);
            state.client.similar(full.Id).then(function (similar) {
                state.detail.similar = similar;
                if (state.view === "detail") render();
            });
        }).catch(function (err) { toast(err.message); render(); });
    }

    function openSeries(item) {
        renderBusy("Lade Serie …");
        Promise.all([state.client.item(item.Id), state.client.seasons(item.Id)]).then(function (parts) {
            state.detail = { item: parts[0], seasons: parts[1], season: null, episodes: [] };
            setView("series", true);
            if (parts[1] && parts[1][0]) openSeason(parts[1][0]);
        }).catch(function (err) { toast(err.message); render(); });
    }

    function renderDetail() {
        var item = state.detail.item;
        var page = U.el("div", { className: "page" });
        var wrap = U.el("div", { className: "detail" });
        var img = state.client.imageUrl(item, "Primary", 500);
        wrap.appendChild(img ? U.el("img", { className: "detail-poster", src: img, alt: "" }) : U.el("div", { className: "detail-poster" }));
        var copy = U.el("div", { className: "detail-copy" });
        copy.appendChild(U.el("h1", { text: U.itemTitle(item) }));
        copy.appendChild(U.el("div", { className: "muted", text: [item.ProductionYear, U.formatRuntime(item.RunTimeTicks), (item.Genres || []).join(", ")].filter(Boolean).join(" · ") }));
        copy.appendChild(U.el("p", { className: "overview", text: item.Overview || "Keine Beschreibung vorhanden." }));
        var actions = U.el("div", { className: "row-actions" });
        var play = U.el("button", { className: "btn primary", "data-focus": "1", "data-focus-start": "1", text: item.UserData && item.UserData.PlaybackPositionTicks ? "Fortsetzen" : "Abspielen" });
        play.addEventListener("click", function () { startItem(item); });
        actions.appendChild(play);
        copy.appendChild(actions);
        wrap.appendChild(copy);
        page.appendChild(wrap);
        var similar = shelf("Mehr davon!", state.detail.similar, false);
        if (similar) page.appendChild(similar);
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function renderSeries() {
        var item = state.detail.item;
        var page = U.el("div", { className: "page" });
        page.appendChild(U.el("h1", { text: item.Name }));
        page.appendChild(U.el("p", { className: "overview", text: item.Overview || "" }));
        var play = U.el("button", { className: "btn primary", "data-focus": "1", "data-focus-start": "1", text: "Abspielen" });
        play.addEventListener("click", function () {
            state.client.episodeToPlay(item.Id).then(function (episode) {
                if (episode) startItem(episode);
                else toast("Keine Folge gefunden.");
            });
        });
        page.appendChild(play);
        var seasons = U.el("div", { className: "row" });
        (state.detail.seasons || []).forEach(function (season) {
            var btn = U.el("button", { className: "btn" + (state.detail.season && state.detail.season.Id === season.Id ? " primary" : ""), "data-focus": "1", text: season.Name });
            btn.addEventListener("click", function () { openSeason(season); });
            seasons.appendChild(btn);
        });
        page.appendChild(seasons);
        (state.detail.episodes || []).forEach(function (episode) {
            var row = U.el("button", { className: "list-item", "data-focus": "1" });
            var img = state.client.imageUrl(episode, "Primary", 360);
            if (img) row.appendChild(U.el("img", { src: img, alt: "" }));
            row.appendChild(U.el("div", { className: "grow" }, [
                U.el("div", { className: "card-title", text: (episode.IndexNumber ? episode.IndexNumber + ". " : "") + episode.Name }),
                U.el("div", { className: "card-sub", text: episode.Overview || U.formatRuntime(episode.RunTimeTicks) })
            ]));
            row.addEventListener("click", function () { openItem(episode); });
            page.appendChild(row);
        });
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function openSeason(season) {
        state.detail.season = season;
        renderBusy("Lade Folgen …");
        state.client.episodes(state.detail.item.Id, season.Id).then(function (episodes) {
            state.detail.episodes = episodes;
            render();
        }).catch(function (err) { toast(err.message); render(); });
    }

    function renderSearch() {
        var page = U.el("div", { className: "page" });
        page.appendChild(U.el("h1", { text: "Suche" }));
        var field = U.el("button", { className: "search-value", "data-focus": "1", "data-focus-start": "1", text: state.search.term || "Titel suchen" });
        field.addEventListener("click", function () {
            Keyboard.open({
                title: "Suche",
                value: state.search.term,
                onDone: function (term) {
                    state.search.term = term;
                    if (!term) { state.search.results = []; render(); return; }
                    renderBusy("Suche …");
                    state.client.search(term).then(function (items) {
                        state.search.results = items;
                        state.view = "search";
                        render();
                    }).catch(function (err) { toast(err.message); state.view = "search"; render(); });
                }
            });
        });
        page.appendChild(field);
        var grid = U.el("div", { className: "grid" });
        state.search.results.forEach(function (item) { grid.appendChild(posterCard(item, false)); });
        page.appendChild(grid);
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function renderSettings() {
        var page = U.el("div", { className: "page" });
        page.appendChild(U.el("h1", { text: "Einstellungen" }));
        page.appendChild(U.el("div", { className: "muted", text: (state.client.credentials.userName || "") + " · " + (state.serverName || state.client.baseUrl) }));
        var list = U.el("div", { className: "settings-list" });
        var firstOption = true;
        function option(label, value, cycle) {
            var btn = U.el("button", { className: "btn", "data-focus": "1", text: label + ": " + value });
            if (firstOption) { btn.setAttribute("data-focus-start", "1"); firstOption = false; }
            btn.addEventListener("click", function () { cycle(); applyStyle(); render(); });
            list.appendChild(btn);
        }
        option("Tonsprache", state.settings.audioLanguage === "de" ? "Deutsch" : (state.settings.audioLanguage || "Standard"), function () {
            state.settings.audioLanguage = state.settings.audioLanguage === "de" ? "en" : (state.settings.audioLanguage === "en" ? "" : "de");
        });
        option("Untertitel", state.settings.subtitleLanguage === "de" ? "Deutsch" : (state.settings.subtitleLanguage ? state.settings.subtitleLanguage : "Aus"), function () {
            state.settings.subtitleLanguage = state.settings.subtitleLanguage === "de" ? "en" : (state.settings.subtitleLanguage === "en" ? "" : "de");
        });
        option("Intro/Abspann", state.settings.skipMode === "auto" ? "Automatisch" : (state.settings.skipMode === "off" ? "Aus" : "Knopf"), function () {
            state.settings.skipMode = state.settings.skipMode === "button" ? "auto" : (state.settings.skipMode === "auto" ? "off" : "button");
        });
        option("Nächste Folge fragen", state.settings.playsNext ? "Ja" : "Nein", function () {
            state.settings.playsNext = !state.settings.playsNext;
        });
        option("Stil", state.settings.style === "dark" ? "Dunkel" : "Cartoon", function () {
            state.settings.style = state.settings.style === "dark" ? "cartoon" : "dark";
        });
        var logoutBtn = U.el("button", { className: "btn primary", "data-focus": "1", text: "Abmelden" });
        logoutBtn.addEventListener("click", logout);
        list.appendChild(logoutBtn);
        page.appendChild(list);
        page.appendChild(U.el("p", { className: "muted", text: "Version " + Api.VERSION + " · Samsung Tizen" }));
        root.innerHTML = "";
        root.appendChild(screen([topbar(), page]));
        Nav.focusFirst();
    }

    function logout() {
        stopQuickConnect();
        localStorage.removeItem("pluuu.session");
        state.client = null;
        state.stack = [];
        state.view = "login";
        render();
    }

    function startItem(item) {
        renderBusy("Bereite Wiedergabe vor …");
        state.client.playbackPlan(item, state.settings).then(function (plan) {
            state.playing = plan.item;
            state.view = "player";
            document.body.classList.add("playing");
            Player.open({
                client: state.client,
                settings: state.settings,
                plan: plan,
                listeners: {
                    overlay: function (visible) { state.playerUi.overlay = visible; paintPlayer(); },
                    time: function (time) { state.playerUi.time = time; paintPlayer(true); },
                    subtitle: function (text) { state.playerUi.subtitle = text; paintPlayer(true); },
                    skip: function (part) {
                        state.playerUi.skip = part;
                        if (part && state.settings.skipMode === "auto") Player.seekTo(part.end);
                        paintPlayer(true);
                    },
                    next: function (item) {
                        state.playerUi.next = state.settings.playsNext ? item : null;
                        paintPlayer(true);
                    },
                    ended: function () {
                        if (state.playerUi.next && state.settings.playsNext) startItem(state.playerUi.next);
                        else closePlayer();
                    },
                    error: function (msg) {
                        toast(msg);
                        Player.fallbackTranscode();
                    },
                    fallback: function () { Player.fallbackTranscode(); },
                    ready: function () { paintPlayer(); }
                }
            });
            paintPlayer();
        }).catch(function (err) {
            toast(err.message);
            render();
        });
    }

    function paintPlayer(soft) {
        if (state.view !== "player") return;
        var existing = document.getElementById("player-ui");
        if (soft && existing) {
            var time = state.playerUi.time;
            var ratio = time.duration ? time.current / time.duration : 0;
            var bar = existing.querySelector(".timeline span");
            if (bar) bar.style.width = Math.round(ratio * 100) + "%";
            var clock = existing.querySelector(".clock");
            if (clock) clock.textContent = U.formatTime(time.current) + " / " + U.formatTime(time.duration);
            var sub = document.getElementById("subtitle");
            if (sub) sub.textContent = state.playerUi.subtitle || "";
            existing.classList.toggle("hidden", !state.playerUi.overlay);
            updateSkipAndNext();
            return;
        }
        root.innerHTML = "";
        var ui = U.el("div", { className: "player-ui" + (state.playerUi.overlay ? "" : " hidden"), id: "player-ui" });
        var planItem = state.playing;
        ui.appendChild(U.el("div", { className: "player-title", text: planItem ? U.itemTitle(planItem) : "Wiedergabe" }));
        ui.appendChild(U.el("div", { className: "clock muted", text: "0:00 / 0:00" }));
        var timeline = U.el("div", { className: "timeline" });
        timeline.appendChild(U.el("span"));
        ui.appendChild(timeline);
        var controls = U.el("div", { className: "player-controls" });
        function ctrl(label, fn) {
            var btn = U.el("button", { className: "btn", "data-focus": "1", text: label });
            btn.addEventListener("click", fn);
            controls.appendChild(btn);
        }
        ctrl("Zurück 10s", function () { Player.seekBy(-10); });
        ctrl("Pause", function () { Player.toggle(); });
        ctrl("Vor 10s", function () { Player.seekBy(10); });
        ctrl("Ton", openAudioMenu);
        ctrl("Untertitel", openSubtitleMenu);
        ctrl("Schließen", closePlayer);
        ui.appendChild(controls);
        root.appendChild(ui);
        var sub = U.el("div", { className: "subtitle", id: "subtitle" });
        document.body.appendChild(sub);
        updateSkipAndNext();
        Nav.focusFirst(ui);
    }

    function updateSkipAndNext() {
        U.$all(".skip-btn, .next-prompt").forEach(function (node) { node.parentNode.removeChild(node); });
        if (state.playerUi.skip && state.settings.skipMode === "button") {
            var skip = U.el("button", { className: "btn primary skip-btn", "data-focus": "1", text: state.playerUi.skip.label });
            skip.addEventListener("click", function () { Player.seekTo(state.playerUi.skip.end); });
            document.body.appendChild(skip);
        }
        if (state.playerUi.next) {
            var box = U.el("div", { className: "next-prompt" });
            box.appendChild(U.el("div", { className: "card-title", text: "Nächste Folge" }));
            box.appendChild(U.el("div", { className: "muted", text: U.itemTitle(state.playerUi.next) }));
            var go = U.el("button", { className: "btn primary", "data-focus": "1", text: "Jetzt starten" });
            go.addEventListener("click", function () { startItem(state.playerUi.next); });
            box.appendChild(go);
            document.body.appendChild(box);
        }
    }

    function openAudioMenu() {
        var planStreams = [];
        var current = state.playing || (state.detail && state.detail.item);
        if (!current) return;
        state.client.item(current.Id).then(function (item) {
            planStreams = (item.MediaStreams || []).filter(function (s) { return s.Type === "Audio"; });
            showChoice("Tonspur", planStreams.map(function (stream) {
                return { label: stream.DisplayTitle || stream.Language || ("Spur " + stream.Index), value: stream.Index };
            }), function (index) {
                Player.changeTracks(index, -1);
            });
        });
    }

    function openSubtitleMenu() {
        var current = state.playing || (state.detail && state.detail.item);
        if (!current) return;
        state.client.item(current.Id).then(function (item) {
            var streams = (item.MediaStreams || []).filter(function (s) { return s.Type === "Subtitle"; });
            var choices = [{ label: "Aus", value: -1 }].concat(streams.map(function (stream) {
                return { label: stream.DisplayTitle || stream.Language || ("Untertitel " + stream.Index), value: stream.Index };
            }));
            showChoice("Untertitel", choices, function (index) {
                Player.changeTracks(null, index);
            });
        });
    }

    function showChoice(title, choices, onPick) {
        root.innerHTML = "";
        var page = U.el("div", { className: "page" });
        page.appendChild(U.el("h1", { text: title }));
        choices.forEach(function (choice) {
            var btn = U.el("button", { className: "btn", "data-focus": "1", text: choice.label });
            btn.addEventListener("click", function () {
                onPick(choice.value);
                paintPlayer();
            });
            page.appendChild(btn);
        });
        var back = U.el("button", { className: "btn primary", "data-focus": "1", text: "Zurück" });
        back.addEventListener("click", function () { paintPlayer(); });
        page.appendChild(back);
        root.appendChild(screen([page]));
        Nav.focusFirst();
    }

    function closePlayer() {
        Player.stop();
        document.body.classList.remove("playing");
        U.$all(".subtitle, .skip-btn, .next-prompt").forEach(function (node) { if (node.parentNode) node.parentNode.removeChild(node); });
        state.playerUi = { overlay: true, skip: null, next: null, subtitle: "", time: { current: 0, duration: 0, paused: false } };
        if (state.stack.length) {
            var prev = state.stack[state.stack.length - 1];
            state.view = prev.view;
        } else state.view = "home";
        render();
        loadHomeSoft();
    }

    function loadHomeSoft() {
        if (!state.client) return;
        state.client.resumeItems().then(function (items) {
            if (state.home.rows[0] && /Weiter/.test(state.home.rows[0].title)) state.home.rows[0].items = items;
        }).catch(function () {});
    }

    function render() {
        applyStyle();
        document.body.classList.toggle("playing", state.view === "player");
        if (!state.client) return renderLogin();
        if (state.view === "home") return renderHome();
        if (state.view === "libraries") return renderLibraries();
        if (state.view === "library") return renderLibrary();
        if (state.view === "detail") return renderDetail();
        if (state.view === "series") return renderSeries();
        if (state.view === "search") return renderSearch();
        if (state.view === "settings") return renderSettings();
        if (state.view === "player") return paintPlayer();
        renderHome();
    }

    function keyName(event) {
        var code = event.keyCode || event.which;
        var key = event.key;
        if (key === "ArrowLeft" || code === 37) return "left";
        if (key === "ArrowUp" || code === 38) return "up";
        if (key === "ArrowRight" || code === 39) return "right";
        if (key === "ArrowDown" || code === 40) return "down";
        if (key === "Enter" || code === 13) return "ok";
        if (key === "Backspace" || code === 10009 || code === 461 || key === "XF86Back") return "back";
        if (code === 415 || code === 10252 || key === "MediaPlayPause" || key === " ") return "play";
        if (code === 19 || code === 413) return "pause";
        if (code === 417 || code === 228) return "ff";
        if (code === 412 || code === 227) return "rw";
        if (code === 413) return "stop";
        return "";
    }

    document.addEventListener("keydown", function (event) {
        var action = keyName(event);
        if (!action) return;
        if (action === "back") {
            event.preventDefault();
            if (!goBack()) {
                try { if (global.tizen) tizen.application.getCurrentApplication().exit(); } catch (err) {}
            }
            return;
        }
        if (state.view === "player" && !Keyboard.isOpen()) {
            if (action === "play" || action === "pause") { event.preventDefault(); Player.toggle(); Player.showOverlay(); return; }
            if (action === "ff") { event.preventDefault(); Player.seekBy(30); return; }
            if (action === "rw") { event.preventDefault(); Player.seekBy(-10); return; }
            if (action === "ok" && !state.playerUi.overlay) { event.preventDefault(); Player.showOverlay(true); paintPlayer(); return; }
            Player.showOverlay();
        }
        if (action === "left" || action === "right" || action === "up" || action === "down") {
            event.preventDefault();
            Nav.move(action);
        } else if (action === "ok") {
            event.preventDefault();
            Nav.activate();
        }
    });

    function restore() {
        applyStyle();
        var session = U.loadJson("pluuu.session", null);
        if (session && session.baseUrl && session.credentials) {
            state.client = new Api.Client(session.baseUrl, session.credentials);
            state.serverName = session.serverName || "";
            state.client.request("GET", "/Users/Me").then(function () { loadHome(); }, function () { logout(); });
            return;
        }
        render();
    }

    try {
        if (global.tizen && tizen.tvinputdevice) {
            ["MediaPlayPause", "MediaPlay", "MediaPause", "MediaStop", "MediaFastForward", "MediaRewind"].forEach(function (key) {
                try { tizen.tvinputdevice.registerKey(key); } catch (err) {}
            });
        }
    } catch (err) {}

    restore();
    global.PluuuApp = { state: state, render: render };
})(window);

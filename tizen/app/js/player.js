(function (global) {
    var U = global.PluuuUtil;
    var htmlVideo = null;
    var usingAv = false;
    var plan = null;
    var client = null;
    var settings = null;
    var listeners = {};
    var progressTimer = null;
    var skipParts = [];
    var nextItem = null;
    var overlayVisible = true;
    var hideTimer = null;
    var subtitleTimer = null;
    var cues = [];
    var lastTime = 0;
    var started = false;

    function emit(name, data) {
        if (listeners[name]) listeners[name](data);
    }

    function hasAvPlay() {
        try {
            return !!(global.webapis && webapis.avplay);
        } catch (err) {
            return false;
        }
    }

    function currentTime() {
        if (usingAv) {
            try { return (webapis.avplay.getCurrentTime() || 0) / 1000; } catch (err) { return lastTime; }
        }
        return htmlVideo ? htmlVideo.currentTime || 0 : 0;
    }

    function duration() {
        if (usingAv) {
            try { return (webapis.avplay.getDuration() || 0) / 1000; } catch (err) { return U.ticksToSeconds(plan && plan.item.RunTimeTicks); }
        }
        if (htmlVideo && htmlVideo.duration && isFinite(htmlVideo.duration)) return htmlVideo.duration;
        return U.ticksToSeconds(plan && plan.item.RunTimeTicks);
    }

    function paused() {
        if (usingAv) {
            try { return webapis.avplay.getState() === "PAUSED"; } catch (err) { return false; }
        }
        return htmlVideo ? htmlVideo.paused : true;
    }

    function showOverlay(sticky) {
        overlayVisible = true;
        emit("overlay", true);
        clearTimeout(hideTimer);
        if (!sticky) hideTimer = setTimeout(function () {
            overlayVisible = false;
            emit("overlay", false);
        }, 4000);
    }

    function parseVtt(text) {
        var blocks = String(text || "").replace(/\r/g, "").split("\n\n");
        var result = [];
        blocks.forEach(function (block) {
            var lines = block.split("\n").filter(Boolean);
            if (!lines.length) return;
            var timeLine = lines[0].indexOf("-->") !== -1 ? lines[0] : lines[1];
            if (!timeLine || timeLine.indexOf("-->") === -1) return;
            var parts = timeLine.split("-->");
            result.push({
                start: stamp(parts[0]),
                end: stamp(parts[1]),
                text: lines.slice(lines[0] === timeLine ? 1 : 2).join("\n").replace(/<[^>]+>/g, "")
            });
        });
        return result;
    }

    function stamp(value) {
        var clean = String(value || "").trim().split(" ")[0].replace(",", ".");
        var bits = clean.split(":");
        if (bits.length === 3) return (+bits[0]) * 3600 + (+bits[1]) * 60 + parseFloat(bits[2]);
        if (bits.length === 2) return (+bits[0]) * 60 + parseFloat(bits[1]);
        return parseFloat(clean) || 0;
    }

    function loadSubtitles(index) {
        cues = [];
        emit("subtitle", "");
        if (index == null || index < 0 || !plan) return;
        var url = client.subtitleUrl(plan.item.Id, plan.source.Id || plan.item.Id, index);
        var xhr = new XMLHttpRequest();
        xhr.open("GET", url, true);
        xhr.onreadystatechange = function () {
            if (xhr.readyState === 4 && xhr.status >= 200 && xhr.status < 300) cues = parseVtt(xhr.responseText);
        };
        xhr.send();
    }

    function tickSubtitles() {
        var time = currentTime();
        var text = "";
        cues.forEach(function (cue) {
            if (time >= cue.start && time <= cue.end) text = cue.text;
        });
        emit("subtitle", text);
        var part = null;
        skipParts.forEach(function (entry) {
            if (time >= entry.start && time < entry.end - 2) part = entry;
        });
        emit("skip", part);
        var dur = duration();
        if (nextItem && dur && time > dur - 35) emit("next", nextItem);
        else emit("next", null);
    }

    function startProgress() {
        stopProgress();
        progressTimer = setInterval(function () {
            lastTime = currentTime();
            if (client && plan) client.reportProgress(plan, lastTime, paused());
            emit("time", { current: lastTime, duration: duration(), paused: paused() });
            tickSubtitles();
        }, 1000);
    }

    function stopProgress() {
        clearInterval(progressTimer);
        progressTimer = null;
    }

    function stopAv() {
        if (!usingAv) return;
        try { webapis.avplay.stop(); } catch (err) {}
        try { webapis.avplay.close(); } catch (err) {}
    }

    function playHtml(url, startAt) {
        usingAv = false;
        htmlVideo.style.display = "block";
        document.getElementById("av-player").style.display = "none";
        htmlVideo.src = url;
        htmlVideo.onloadedmetadata = function () {
            if (startAt) htmlVideo.currentTime = startAt;
            htmlVideo.play().catch(function () {});
        };
        htmlVideo.onended = function () { emit("ended"); };
        htmlVideo.onerror = function () { emit("error", "Wiedergabe fehlgeschlagen."); };
        htmlVideo.load();
    }

    function playAv(url, startAt) {
        usingAv = true;
        htmlVideo.style.display = "none";
        var av = document.getElementById("av-player");
        av.style.display = "block";
        stopAv();
        webapis.avplay.open(url);
        webapis.avplay.setDisplayRect(0, 0, 1920, 1080);
        try { webapis.avplay.setDisplayMethod("PLAYER_DISPLAY_MODE_LETTER_BOX"); } catch (err) {}
        webapis.avplay.setListener({
            onbufferingstart: function () { emit("buffer", true); },
            onbufferingcomplete: function () { emit("buffer", false); },
            oncurrentplaytime: function (ms) { lastTime = ms / 1000; },
            onstreamcompleted: function () { emit("ended"); },
            onerror: function () { emit("error", "AVPlay konnte den Titel nicht öffnen."); },
            onerrormsg: function (event, msg) { emit("error", msg || "AVPlay-Fehler"); }
        });
        webapis.avplay.prepareAsync(function () {
            if (startAt) {
                try { webapis.avplay.seekTo(Math.floor(startAt * 1000)); } catch (err) {}
            }
            webapis.avplay.play();
            applyAvTracks();
        }, function () {
            emit("fallback");
        });
    }

    function applyAvTracks() {
        if (!usingAv || !plan) return;
        try {
            var tracks = webapis.avplay.getTotalTrackInfo() || [];
            var audioWanted = plan.audioIndex;
            var subWanted = plan.subtitleIndex;
            tracks.forEach(function (track) {
                var extra = {};
                try { extra = JSON.parse(track.extra_info || "{}"); } catch (err) {}
                if (track.type === "AUDIO" && extra.language && U.langMatch(extra.language, settings.audioLanguage || "de")) {
                    webapis.avplay.setSelectTrack("AUDIO", track.index);
                }
                if (track.type === "TEXT" && subWanted >= 0) {
                    webapis.avplay.setSelectTrack("TEXT", track.index);
                }
            });
            if (audioWanted != null) {
                /* Jellyfin already selected the stream for transcodes; direct play uses language match above. */
            }
        } catch (err) {}
    }

    function startPlayback(url, startAt) {
        if (hasAvPlay()) {
            try {
                playAv(url, startAt);
                return;
            } catch (err) {
                playHtml(url, startAt);
                return;
            }
        }
        playHtml(url, startAt);
    }

    function open(opts) {
        client = opts.client;
        settings = opts.settings || {};
        listeners = opts.listeners || {};
        htmlVideo = document.getElementById("html-player");
        plan = opts.plan;
        started = false;
        skipParts = [];
        nextItem = null;
        var resume = 0;
        if (plan.item.UserData && plan.item.UserData.PlaybackPositionTicks) {
            resume = U.ticksToSeconds(plan.item.UserData.PlaybackPositionTicks);
        }
        emit("status", "Starte Wiedergabe …");
        startPlayback(plan.url, resume);
        started = true;
        client.reportStart(plan, resume);
        startProgress();
        loadSubtitles(plan.subtitleIndex);
        client.skipParts(plan.item).then(function (parts) { skipParts = parts || []; });
        if (plan.item.Type === "Episode") {
            client.nextEpisode(plan.item).then(function (item) { nextItem = item; });
        }
        showOverlay(true);
        emit("ready", plan);
    }

    function toggle() {
        if (usingAv) {
            try {
                if (webapis.avplay.getState() === "PLAYING") webapis.avplay.pause();
                else webapis.avplay.play();
            } catch (err) {}
        } else if (htmlVideo) {
            if (htmlVideo.paused) htmlVideo.play().catch(function () {});
            else htmlVideo.pause();
        }
        showOverlay();
        emit("time", { current: currentTime(), duration: duration(), paused: paused() });
    }

    function seekBy(delta) {
        seekTo(currentTime() + delta);
    }

    function seekTo(seconds) {
        seconds = Math.max(0, seconds);
        if (usingAv) {
            try { webapis.avplay.seekTo(Math.floor(seconds * 1000)); } catch (err) {}
        } else if (htmlVideo) {
            htmlVideo.currentTime = seconds;
        }
        showOverlay();
    }

    function stop() {
        var time = currentTime();
        stopProgress();
        clearTimeout(hideTimer);
        if (client && plan) client.reportStop(plan, time);
        if (usingAv) stopAv();
        if (htmlVideo) {
            htmlVideo.pause();
            htmlVideo.removeAttribute("src");
            htmlVideo.load();
            htmlVideo.style.display = "none";
        }
        document.getElementById("av-player").style.display = "none";
        cues = [];
        plan = null;
        started = false;
        emit("subtitle", "");
    }

    function changeTracks(audioIndex, subtitleIndex) {
        if (!plan) return Promise.resolve();
        plan.audioIndex = audioIndex;
        plan.subtitleIndex = subtitleIndex;
        var time = currentTime();
        return client.playbackPlan(plan.item, settings, { audioIndex: audioIndex, subtitleIndex: subtitleIndex < 0 ? -1 : subtitleIndex }).then(function (nextPlan) {
            var keep = plan;
            plan = nextPlan;
            plan.audioIndex = audioIndex;
            plan.subtitleIndex = subtitleIndex;
            if (usingAv) stopAv();
            startPlayback(plan.method === "DirectPlay" && nextPlan.method === "DirectPlay" && audioIndex == null ? keep.url : (nextPlan.transcodeUrl && nextPlan.method !== "DirectPlay" ? nextPlan.transcodeUrl : nextPlan.url), time);
            loadSubtitles(subtitleIndex);
        });
    }

    function fallbackTranscode() {
        if (!plan || !plan.transcodeUrl) return;
        plan.method = "Transcode";
        plan.url = plan.transcodeUrl;
        startPlayback(plan.transcodeUrl, currentTime());
    }

    global.PluuuPlayer = {
        open: open,
        toggle: toggle,
        seekBy: seekBy,
        seekTo: seekTo,
        stop: stop,
        currentTime: currentTime,
        duration: duration,
        paused: paused,
        showOverlay: showOverlay,
        changeTracks: changeTracks,
        fallbackTranscode: fallbackTranscode,
        hasAvPlay: hasAvPlay,
        isActive: function () { return started; }
    };
})(window);

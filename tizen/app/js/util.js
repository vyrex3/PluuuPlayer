(function (global) {
    var TICKS = 10000000;

    function $(sel, root) {
        return (root || document).querySelector(sel);
    }

    function $all(sel, root) {
        return Array.prototype.slice.call((root || document).querySelectorAll(sel));
    }

    function el(tag, attrs, children) {
        var node = document.createElement(tag);
        var key;
        attrs = attrs || {};
        for (key in attrs) {
            if (!Object.prototype.hasOwnProperty.call(attrs, key)) continue;
            if (key === "className") node.className = attrs[key];
            else if (key === "text") node.textContent = attrs[key];
            else if (key === "html") node.innerHTML = attrs[key];
            else if (key.indexOf("on") === 0 && typeof attrs[key] === "function") node.addEventListener(key.slice(2).toLowerCase(), attrs[key]);
            else if (attrs[key] === false || attrs[key] == null) continue;
            else if (attrs[key] === true) node.setAttribute(key, "");
            else node.setAttribute(key, attrs[key]);
        }
        (children || []).forEach(function (child) {
            if (child == null) return;
            node.appendChild(typeof child === "string" ? document.createTextNode(child) : child);
        });
        return node;
    }

    function encode(value) {
        return encodeURIComponent(String(value)).replace(/[!'()*]/g, function (ch) {
            return "%" + ch.charCodeAt(0).toString(16).toUpperCase();
        });
    }

    function ticksToSeconds(ticks) {
        return ticks ? ticks / TICKS : 0;
    }

    function secondsToTicks(seconds) {
        return Math.round((seconds || 0) * TICKS);
    }

    function formatTime(seconds) {
        seconds = Math.max(0, Math.floor(seconds || 0));
        var h = Math.floor(seconds / 3600);
        var m = Math.floor((seconds % 3600) / 60);
        var s = seconds % 60;
        function pad(n) { return n < 10 ? "0" + n : String(n); }
        return h ? h + ":" + pad(m) + ":" + pad(s) : m + ":" + pad(s);
    }

    function formatRuntime(ticks) {
        var minutes = Math.round(ticksToSeconds(ticks) / 60);
        if (!minutes) return "";
        if (minutes < 60) return minutes + " Min.";
        return Math.floor(minutes / 60) + " Std. " + (minutes % 60) + " Min.";
    }

    function uuid() {
        var stored = localStorage.getItem("pluuu.deviceId");
        if (stored) return stored;
        var id = "tizen-" + Math.random().toString(16).slice(2) + Date.now().toString(16);
        localStorage.setItem("pluuu.deviceId", id);
        return id;
    }

    function loadJson(key, fallback) {
        try {
            var raw = localStorage.getItem(key);
            return raw ? JSON.parse(raw) : fallback;
        } catch (err) {
            return fallback;
        }
    }

    function saveJson(key, value) {
        localStorage.setItem(key, JSON.stringify(value));
    }

    function langMatch(code, wanted) {
        if (!wanted) return false;
        var a = String(code || "").toLowerCase();
        var b = String(wanted || "").toLowerCase();
        if (!a || !b) return false;
        if (a === b) return true;
        var aliases = {
            de: ["de", "deu", "ger", "german", "deutsch"],
            deu: ["de", "deu", "ger", "german", "deutsch"],
            ger: ["de", "deu", "ger", "german", "deutsch"],
            en: ["en", "eng", "english"],
            eng: ["en", "eng", "english"]
        };
        var list = aliases[b] || [b];
        return list.indexOf(a) !== -1;
    }

    function isGerman(code) {
        return langMatch(code, "de");
    }

    function itemTitle(item) {
        if (!item) return "";
        if (item.Type === "Episode") {
            var season = item.ParentIndexNumber != null ? item.ParentIndexNumber : "?";
            var episode = item.IndexNumber != null ? item.IndexNumber : "?";
            return (item.SeriesName || "") + " · S" + season + "E" + episode + " · " + (item.Name || "");
        }
        return item.Name || item.SeriesName || "Ohne Titel";
    }

    function progressRatio(item) {
        var data = item && item.UserData;
        if (!data) return 0;
        if (data.PlayedPercentage) return Math.min(1, data.PlayedPercentage / 100);
        if (data.PlaybackPositionTicks && item.RunTimeTicks) return Math.min(1, data.PlaybackPositionTicks / item.RunTimeTicks);
        return 0;
    }

    function clamp(n, min, max) {
        return Math.max(min, Math.min(max, n));
    }

    global.PluuuUtil = {
        $: $,
        $all: $all,
        el: el,
        encode: encode,
        ticksToSeconds: ticksToSeconds,
        secondsToTicks: secondsToTicks,
        formatTime: formatTime,
        formatRuntime: formatRuntime,
        uuid: uuid,
        loadJson: loadJson,
        saveJson: saveJson,
        langMatch: langMatch,
        isGerman: isGerman,
        itemTitle: itemTitle,
        progressRatio: progressRatio,
        clamp: clamp
    };
})(window);

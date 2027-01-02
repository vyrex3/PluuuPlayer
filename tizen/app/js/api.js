(function (global) {
    var U = global.PluuuUtil;
    var VERSION = "0.23.1";
    var CLIENT = "Pluuu Player";

    function JellyfinError(message, status) {
        this.name = "JellyfinError";
        this.message = message;
        this.status = status || 0;
        this.isUnauthorized = status === 401;
    }
    JellyfinError.prototype = Object.create(Error.prototype);

    function Client(baseUrl, credentials) {
        this.baseUrl = String(baseUrl || "").replace(/\/+$/, "");
        this.credentials = credentials || null;
        this.deviceId = U.uuid();
    }

    Client.prototype.authHeader = function () {
        var parts = [
            'Client="' + CLIENT + '"',
            'Device="Samsung TV"',
            'DeviceId="' + this.deviceId + '"',
            'Version="' + VERSION + '"'
        ];
        if (this.credentials && this.credentials.accessToken) {
            parts.push('Token="' + this.credentials.accessToken + '"');
        }
        return "MediaBrowser " + parts.join(", ");
    };

    Client.prototype.url = function (path, query) {
        var params = [];
        var key;
        query = query || {};
        if (this.credentials && this.credentials.userId && query.userId == null && path.indexOf("/Users/") !== 0) {
            query.userId = this.credentials.userId;
        }
        for (key in query) {
            if (!Object.prototype.hasOwnProperty.call(query, key) || query[key] == null || query[key] === "") continue;
            if (Object.prototype.toString.call(query[key]) === "[object Array]") {
                query[key].forEach(function (value) {
                    params.push(U.encode(key) + "=" + U.encode(value));
                });
            } else {
                params.push(U.encode(key) + "=" + U.encode(query[key]));
            }
        }
        return this.baseUrl + path + (params.length ? "?" + params.join("&") : "");
    };

    Client.prototype.request = function (method, path, query, body) {
        var self = this;
        return new Promise(function (resolve, reject) {
            var xhr = new XMLHttpRequest();
            xhr.open(method, self.url(path, query || {}), true);
            xhr.setRequestHeader("Accept", "application/json");
            xhr.setRequestHeader("Authorization", self.authHeader());
            if (body != null) xhr.setRequestHeader("Content-Type", "application/json");
            xhr.timeout = 30000;
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== 4) return;
                if (xhr.status >= 200 && xhr.status < 300) {
                    if (!xhr.responseText) return resolve(null);
                    try {
                        resolve(JSON.parse(xhr.responseText));
                    } catch (err) {
                        resolve(xhr.responseText);
                    }
                    return;
                }
                if (xhr.status === 401) return reject(new JellyfinError("Anmeldung abgelehnt. Prüfe Benutzername und Passwort.", 401));
                if (xhr.status === 403) return reject(new JellyfinError("Dein Benutzer darf das auf diesem Server nicht.", 403));
                if (!xhr.status) return reject(new JellyfinError("Keine Verbindung zum Server."));
                reject(new JellyfinError("Der Server meldet einen Fehler (HTTP " + xhr.status + ").", xhr.status));
            };
            xhr.ontimeout = function () { reject(new JellyfinError("Der Server antwortet nicht.")); };
            xhr.onerror = function () { reject(new JellyfinError("Keine Verbindung zum Server.")); };
            xhr.send(body != null ? JSON.stringify(body) : null);
        });
    };

    Client.prototype.imageUrl = function (item, kind, width) {
        if (!item) return "";
        var tag;
        var id = item.Id;
        kind = kind || "Primary";
        if (kind === "Primary" && item.Type === "Episode" && item.SeriesId && item.SeriesPrimaryImageTag) {
            id = item.SeriesId;
            tag = item.SeriesPrimaryImageTag;
        } else if (item.ImageTags && item.ImageTags[kind]) {
            tag = item.ImageTags[kind];
        } else if (kind !== "Backdrop" && item.BackdropImageTags && item.BackdropImageTags[0]) {
            kind = "Backdrop";
            tag = item.BackdropImageTags[0];
        } else if (item.ParentBackdropItemId && item.ParentBackdropImageTags && item.ParentBackdropImageTags[0]) {
            id = item.ParentBackdropItemId;
            kind = "Backdrop";
            tag = item.ParentBackdropImageTags[0];
        } else if (item.ImageTags && item.ImageTags.Primary) {
            kind = "Primary";
            tag = item.ImageTags.Primary;
        }
        if (!tag) return "";
        var query = { tag: tag, maxWidth: width || 400, quality: 80 };
        if (this.credentials && this.credentials.accessToken) query.api_key = this.credentials.accessToken;
        return this.url("/Items/" + id + "/Images/" + kind, query);
    };

    function candidateUrls(input) {
        var text = String(input || "").trim().replace(/\/web(\/.*)?$/i, "").replace(/\/+$/, "");
        if (!text || text.indexOf(" ") !== -1) return [];
        var host = text.split("/")[0];
        var path = text.indexOf("/") === -1 ? "" : "/" + text.split("/").slice(1).join("/");
        if (/:\/\//.test(text)) return [text];
        if (host.indexOf(":") !== -1) return ["http://" + text, "https://" + text];
        return ["https://" + text, "http://" + text, "http://" + host + ":8096" + path];
    }

    function discover(input) {
        var urls = candidateUrls(input);
        if (!urls.length) return Promise.reject(new JellyfinError("Das ist keine gültige Serveradresse."));
        var index = 0;
        function next() {
            if (index >= urls.length) return Promise.reject(new JellyfinError("Unter dieser Adresse antwortet kein Jellyfin-Server."));
            var url = urls[index++];
            var client = new Client(url);
            return client.request("GET", "/System/Info/Public").then(function (info) {
                if (!info || !info.Id) return next();
                return { client: client, info: info };
            }, function () { return next(); });
        }
        return next();
    }

    Client.prototype.signIn = function (userName, password) {
        var self = this;
        return this.request("POST", "/Users/AuthenticateByName", {}, { Username: userName, Pw: password || "" }).then(function (result) {
            self.credentials = {
                userId: result.User.Id,
                userName: result.User.Name,
                accessToken: result.AccessToken,
                serverName: result.User.ServerName || ""
            };
            return self;
        });
    };

    Client.prototype.quickConnectEnabled = function () {
        return this.request("GET", "/QuickConnect/Enabled").then(function (value) {
            return value === true || value === "true";
        }, function () { return false; });
    };

    Client.prototype.startQuickConnect = function () {
        return this.request("POST", "/QuickConnect/Initiate");
    };

    Client.prototype.quickConnectState = function (secret) {
        return this.request("GET", "/QuickConnect/Connect", { secret: secret });
    };

    Client.prototype.signInQuickConnect = function (secret) {
        var self = this;
        return this.request("POST", "/Users/AuthenticateWithQuickConnect", {}, { Secret: secret }).then(function (result) {
            self.credentials = {
                userId: result.User.Id,
                userName: result.User.Name,
                accessToken: result.AccessToken
            };
            return self;
        });
    };

    Client.prototype.libraries = function () {
        return this.request("GET", "/UserViews").then(function (page) { return (page && page.Items) || []; });
    };

    Client.prototype.resumeItems = function () {
        return this.request("GET", "/UserItems/Resume", {
            limit: 24,
            mediaTypes: "Video",
            enableTotalRecordCount: false,
            imageTypeLimit: 1,
            enableImageTypes: ["Primary", "Thumb", "Backdrop"]
        }).then(function (page) { return (page && page.Items) || []; });
    };

    Client.prototype.nextUp = function () {
        return this.request("GET", "/Shows/NextUp", {
            limit: 24,
            enableResumable: false,
            enableTotalRecordCount: false,
            imageTypeLimit: 1,
            enableImageTypes: ["Primary", "Thumb", "Backdrop"]
        }).then(function (page) { return (page && page.Items) || []; });
    };

    Client.prototype.latest = function (libraryId) {
        return this.request("GET", "/Items/Latest", {
            parentId: libraryId,
            limit: 20,
            imageTypeLimit: 1,
            enableImageTypes: ["Primary", "Thumb", "Backdrop"]
        }).then(function (items) { return items || []; });
    };

    Client.prototype.items = function (opts) {
        opts = opts || {};
        return this.request("GET", "/Items", {
            parentId: opts.parentId,
            includeItemTypes: opts.types,
            recursive: opts.recursive !== false,
            searchTerm: opts.searchTerm,
            sortBy: opts.sortBy || "SortName",
            sortOrder: "Ascending",
            startIndex: opts.startIndex || 0,
            limit: opts.limit || 60,
            fields: opts.fields,
            imageTypeLimit: 1,
            enableImageTypes: ["Primary", "Thumb", "Backdrop"]
        });
    };

    Client.prototype.item = function (id) {
        return this.request("GET", "/Items/" + id, {
            fields: ["Overview", "Genres", "People", "MediaSources", "MediaStreams", "Chapters"],
            enableImageTypes: ["Primary", "Thumb", "Backdrop"],
            imageTypeLimit: 1
        });
    };

    Client.prototype.seasons = function (seriesId) {
        return this.request("GET", "/Shows/" + seriesId + "/Seasons").then(function (page) { return (page && page.Items) || []; });
    };

    Client.prototype.episodes = function (seriesId, seasonId) {
        return this.request("GET", "/Shows/" + seriesId + "/Episodes", {
            seasonId: seasonId,
            fields: "Overview",
            imageTypeLimit: 1,
            enableImageTypes: ["Primary", "Thumb", "Backdrop"]
        }).then(function (page) { return (page && page.Items) || []; });
    };

    Client.prototype.nextEpisode = function (item) {
        if (!item || item.Type !== "Episode" || !item.SeriesId) return Promise.resolve(null);
        return this.request("GET", "/Shows/" + item.SeriesId + "/Episodes", {
            startItemId: item.Id,
            limit: 2,
            isMissing: false
        }).then(function (page) {
            var items = (page && page.Items) || [];
            for (var i = 0; i < items.length; i++) if (items[i].Id !== item.Id) return items[i];
            return null;
        });
    };

    Client.prototype.episodeToPlay = function (seriesId) {
        var self = this;
        return this.request("GET", "/Shows/NextUp", { seriesId: seriesId, limit: 1 }).then(function (page) {
            if (page && page.Items && page.Items[0]) return page.Items[0];
            return self.request("GET", "/Shows/" + seriesId + "/Episodes", { limit: 1 }).then(function (eps) {
                return eps && eps.Items && eps.Items[0] ? eps.Items[0] : null;
            });
        });
    };

    Client.prototype.search = function (term) {
        return this.items({
            searchTerm: term,
            recursive: true,
            types: ["Movie", "Series", "Episode"],
            limit: 48,
            fields: ["Overview", "Genres"]
        }).then(function (page) { return (page && page.Items) || []; });
    };

    Client.prototype.similar = function (id) {
        return this.request("GET", "/Items/" + id + "/Similar", { limit: 16 }).then(function (page) {
            return ((page && page.Items) || []).filter(function (item) { return item.Id !== id; });
        }, function () { return []; });
    };

    function deviceProfile() {
        return {
            Name: "Pluuu Player Tizen",
            MaxStreamingBitrate: 120000000,
            MaxStaticBitrate: 1000000000,
            DirectPlayProfiles: [{
                Type: "Video",
                Container: "mp4,m4v,mov,mkv,webm,ts,mpegts,avi",
                VideoCodec: "h264,hevc,mpeg4,vp8,vp9,av1",
                AudioCodec: "aac,mp3,ac3,eac3,flac,opus,vorbis,pcm"
            }],
            TranscodingProfiles: [{
                Type: "Video",
                Context: "Streaming",
                Protocol: "hls",
                Container: "ts",
                VideoCodec: "h264",
                AudioCodec: "aac,ac3,mp3",
                MaxAudioChannels: "6",
                MinSegments: 2,
                BreakOnNonKeyFrames: true
            }],
            SubtitleProfiles: [
                { Format: "vtt", Method: "External" },
                { Format: "srt", Method: "External" },
                { Format: "ass", Method: "Encode" },
                { Format: "ssa", Method: "Encode" },
                { Format: "pgssub", Method: "Encode" }
            ]
        };
    }

    function pickStream(streams, type, language) {
        var list = (streams || []).filter(function (stream) { return stream.Type === type; });
        var i;
        if (language) {
            for (i = 0; i < list.length; i++) if (U.langMatch(list[i].Language, language)) return list[i];
        }
        for (i = 0; i < list.length; i++) if (list[i].IsDefault) return list[i];
        return list[0] || null;
    }

    Client.prototype.playbackPlan = function (item, settings, selection) {
        var self = this;
        settings = settings || {};
        selection = selection || {};
        return this.item(item.Id).then(function (full) {
            var source = (full.MediaSources && full.MediaSources[0]) || {};
            var audio = selection.audioIndex != null ? { Index: selection.audioIndex } : pickStream(source.MediaStreams || full.MediaStreams, "Audio", settings.audioLanguage || "de");
            var subtitle = selection.subtitleIndex === -1 ? null : (selection.subtitleIndex != null ? { Index: selection.subtitleIndex } : pickStream(source.MediaStreams || full.MediaStreams, "Subtitle", settings.subtitleLanguage));
            var body = {
                UserId: self.credentials.userId,
                MediaSourceId: source.Id,
                AudioStreamIndex: audio ? audio.Index : null,
                SubtitleStreamIndex: subtitle ? subtitle.Index : null,
                EnableDirectPlay: true,
                EnableDirectStream: true,
                EnableTranscoding: true,
                AutoOpenLiveStream: true,
                MaxStreamingBitrate: 120000000,
                DeviceProfile: deviceProfile()
            };
            return self.request("POST", "/Items/" + item.Id + "/PlaybackInfo", {}, body).then(function (info) {
                var media = (info.MediaSources && info.MediaSources[0]) || source;
                var playSessionId = info.PlaySessionId;
                var token = self.credentials.accessToken;
                var direct = self.baseUrl + "/Videos/" + item.Id + "/stream?static=true&mediaSourceId=" + U.encode(media.Id || item.Id) +
                    "&playSessionId=" + U.encode(playSessionId || "") + "&deviceId=" + U.encode(self.deviceId) + "&api_key=" + U.encode(token);
                var transcode = media.TranscodingUrl ? (media.TranscodingUrl.indexOf("://") === -1 ? self.baseUrl + media.TranscodingUrl : media.TranscodingUrl) : "";
                if (transcode && transcode.indexOf("api_key=") === -1) transcode += (transcode.indexOf("?") === -1 ? "?" : "&") + "api_key=" + U.encode(token);
                var canDirect = media.SupportsDirectPlay !== false;
                var url = canDirect ? direct : (transcode || direct);
                var method = canDirect ? "DirectPlay" : "Transcode";
                if (!canDirect && !transcode) {
                    url = self.baseUrl + "/Videos/" + item.Id + "/master.m3u8?mediaSourceId=" + U.encode(media.Id || item.Id) +
                        "&playSessionId=" + U.encode(playSessionId || "") + "&api_key=" + U.encode(token) + "&VideoCodec=h264&AudioCodec=aac";
                    method = "Transcode";
                }
                return {
                    item: full,
                    source: media,
                    playSessionId: playSessionId,
                    url: url,
                    directUrl: direct,
                    transcodeUrl: transcode,
                    method: method,
                    audioIndex: audio ? audio.Index : null,
                    subtitleIndex: subtitle ? subtitle.Index : -1,
                    streams: media.MediaStreams || full.MediaStreams || []
                };
            });
        });
    };

    Client.prototype.subtitleUrl = function (itemId, sourceId, index) {
        return this.url("/Videos/" + itemId + "/" + sourceId + "/Subtitles/" + index + "/Stream.vtt", {
            api_key: this.credentials.accessToken
        });
    };

    function reportBody(plan, seconds, paused) {
        return {
            ItemId: plan.item.Id,
            MediaSourceId: plan.source && plan.source.Id,
            PlaySessionId: plan.playSessionId,
            PlayMethod: plan.method === "Transcode" ? "Transcode" : "DirectPlay",
            PositionTicks: U.secondsToTicks(seconds),
            IsPaused: !!paused,
            CanSeek: true,
            AudioStreamIndex: plan.audioIndex,
            SubtitleStreamIndex: plan.subtitleIndex === -1 ? null : plan.subtitleIndex
        };
    }

    Client.prototype.reportStart = function (plan, seconds) {
        return this.request("POST", "/Sessions/Playing", {}, reportBody(plan, seconds, false)).catch(function () {});
    };
    Client.prototype.reportProgress = function (plan, seconds, paused) {
        return this.request("POST", "/Sessions/Playing/Progress", {}, reportBody(plan, seconds, paused)).catch(function () {});
    };
    Client.prototype.reportStop = function (plan, seconds) {
        return this.request("POST", "/Sessions/Playing/Stopped", {}, reportBody(plan, seconds, true)).catch(function () {});
    };

    function readSkipParts(json) {
        var parts = [];
        if (!json) return parts;
        var items = json.Items || json;
        if (Object.prototype.toString.call(items) === "[object Array]") {
            items.forEach(function (item) {
                var kind = String(item.Type || "").toLowerCase();
                var start = (item.StartTicks || 0) / 10000000;
                var end = (item.EndTicks || 0) / 10000000;
                if (end - start >= 5) parts.push({ kind: kind, start: start, end: end, label: skipLabel(kind) });
            });
            return parts;
        }
        [["Introduction", "intro"], ["Recap", "recap"], ["Credits", "outro"], ["Preview", "preview"]].forEach(function (pair) {
            var block = json[pair[0]];
            if (!block) return;
            var start = block.Start != null ? block.Start : block.IntroStart;
            var end = block.End != null ? block.End : block.IntroEnd;
            if (end - start >= 5) parts.push({ kind: pair[1], start: start, end: end, label: skipLabel(pair[1]) });
        });
        return parts;
    }

    function skipLabel(kind) {
        if (kind === "intro" || kind === "introduction") return "Intro überspringen";
        if (kind === "recap") return "Rückblick überspringen";
        if (kind === "outro" || kind === "credits") return "Abspann überspringen";
        if (kind === "preview") return "Vorschau überspringen";
        if (kind === "commercial") return "Werbung überspringen";
        return "Überspringen";
    }

    function chaptersToSkip(chapters, duration) {
        var names = [
            { kind: "recap", re: /recap|rückblick|rueckblick|previously/i },
            { kind: "intro", re: /intro|opening|vorspann|titelsong/i },
            { kind: "outro", re: /outro|ending|abspann|credits/i }
        ];
        var parts = [];
        (chapters || []).forEach(function (chapter, index) {
            var title = chapter.Name || "";
            var start = (chapter.StartPositionTicks || 0) / 10000000;
            var end = chapters[index + 1] ? chapters[index + 1].StartPositionTicks / 10000000 : duration;
            names.forEach(function (entry) {
                if (entry.re.test(title) && end - start >= 5) parts.push({ kind: entry.kind, start: start, end: end, label: skipLabel(entry.kind) });
            });
        });
        return parts;
    }

    Client.prototype.skipParts = function (item) {
        var self = this;
        var paths = ["/MediaSegments/" + item.Id];
        if (item.Type === "Episode") paths.push("/Episode/" + item.Id + "/IntroSkipperSegments");
        function tryPath(i) {
            if (i >= paths.length) {
                var duration = U.ticksToSeconds(item.RunTimeTicks);
                return Promise.resolve(chaptersToSkip(item.Chapters, duration));
            }
            return self.request("GET", paths[i]).then(function (json) {
                var parts = readSkipParts(json);
                return parts.length ? parts : tryPath(i + 1);
            }, function () { return tryPath(i + 1); });
        }
        return tryPath(0);
    };

    global.PluuuApi = {
        Client: Client,
        discover: discover,
        JellyfinError: JellyfinError,
        pickStream: pickStream,
        VERSION: VERSION
    };
})(window);

"""Prüft die Servererweiterung mit nachgespielten Diensten: python -m unittest test_entdecken"""
import contextlib
import io
import json
import threading
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request

import pluuu_entdecken as entdecken
import simulation


class Parsing(unittest.TestCase):
    def check(self, query, **wanted):
        found = entdecken.parse(query)
        self.assertEqual({key: found[key] for key in wanted}, wanted, query)

    def test_reads_what_people_type(self):
        self.check("Game of Thrones S01E01", title="game of thrones", season=1, episode=1)
        self.check("Naruto 1x10", title="naruto", season=1, episode=10)
        self.check("Dark Staffel 2 Folge 3", title="dark", season=2, episode=3)
        self.check("Naruto 27", title="naruto", absolute=27, episode=None)
        self.check("Sturmwarnung 1998", title="Sturmwarnung", year=1998)
        self.check("Blade Runner 2049", title="Blade Runner", year=2049)
        self.check("1917", title="1917", year=None, absolute=None)
        self.check("tmdb:1399", tmdb=1399)
        self.check("tvdb 121361", tvdb=121361)

    def test_letters(self):
        self.assertEqual(entdecken.plain("Naruto: Shippūden"), "naruto shippuden")
        self.assertEqual(entdecken.plain("Schindler’s Größe"), "schindlers grosse")


class Server(unittest.TestCase):
    def setUp(self):
        self.world = simulation.World()
        self.server = entdecken.serve(simulation.settings(self.world))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def ask(self, method, path, body=None, user="nela", header=None):
        request = urllib.request.Request(f"http://127.0.0.1:{self.server.server_address[1]}/api/v1/{path}", json.dumps(body).encode() if body is not None else None,
                                         {"Authorization": header if header is not None else f'MediaBrowser Client="Pluuu Player", Token="token-{user}"'}, method=method)
        try:
            with urllib.request.urlopen(request, timeout=20) as answer:
                return answer.status, json.loads(answer.read())
        except urllib.error.HTTPError as error:
            with error:
                return error.code, json.loads(error.read())

    def get(self, path, user="nela"):
        status, data = self.ask("GET", path, user=user)
        self.assertEqual(status, 200, data)
        return data

    def wait(self, id, user="nela"):
        seen = []
        for _ in range(200):
            answer = self.get(f"resolve/{id}", user)
            seen.append(answer["status"])
            if answer["status"] in ("ready", "failed"):
                return answer, list(dict.fromkeys(seen))
            time.sleep(0.05)
        self.fail(f"Kein Ende: {seen[-1]}")

    # Anmeldung

    def test_only_with_a_jellyfin_login(self):
        for header in ("", 'MediaBrowser Token="falsch-falsch"', 'MediaBrowser Token="a b"'):
            self.assertEqual(self.ask("GET", "capabilities", header=header), (401, {"code": "login"}))
        self.assertEqual(self.ask("GET", "capabilities", user="gesperrt")[0], 403)
        self.assertTrue(self.get("capabilities")["canSearchMovies"])
        # Der Token geht nur an Jellyfin.
        self.assertEqual(self.world.count("token-nela"), 0)

    # Katalog

    def test_rows(self):
        rows = self.get("discover")["rows"]
        self.assertIn("anime", [row["id"] for row in rows])
        first = self.get("discover/beliebt")
        second = self.get("discover/beliebt?page=2")
        self.assertTrue(first["hasMore"])
        self.assertFalse({item["tmdbId"] for item in first["items"]} & {item["tmdbId"] for item in second["items"]})
        self.assertEqual({item["title"] for item in self.get("discover/anime")["items"]}, {"Naruto", "Naruto Shippuden", "Boruto: Naruto Next Generations"})
        self.assertTrue(self.get("discover/film-tipps")["items"])
        self.assertEqual(self.ask("GET", "discover/quatsch")[0], 404)
        # Stöbern sucht nirgends nach Quellen.
        self.assertEqual(self.world.count("/command") + self.world.count("searchTerm"), 0)

    def test_finds_what_is_not_in_the_library(self):
        found = self.get("search?query=Game%20of%20Thrones")["items"][0]
        self.assertEqual((found["title"], found["library"]), ("Game of Thrones", None))
        details = self.get("tv/1399")
        self.assertEqual([season["episodes"] for season in details["seasons"]], [10, 10, 10])
        self.assertEqual((details["tvdbId"], details["age"], details["runtime"]), (121361, 16, 55))
        self.assertEqual(len(self.get("tv/1399/season/2")["episodes"]), 10)
        self.assertEqual(self.get("search?query=Game%20of%20Thrones%20S01E01")["episode"], {"season": 1, "episode": 1})
        self.assertEqual(self.get("search?query=tvdb:121361")["items"][0]["tmdbId"], 1399)

    def test_names_that_look_alike(self):
        self.assertEqual([item["title"] for item in self.get("search?query=Naruto")["items"]], ["Naruto", "Naruto Shippuden", "Boruto: Naruto Next Generations"])
        self.assertEqual(self.get("search?query=Naruto%20Shippuden")["items"][0]["tmdbId"], 31910)
        found = self.get("search?query=Naruto%20S01E10")
        self.assertEqual((found["items"][0]["tmdbId"], found["episode"]), (46260, {"season": 1, "episode": 10}))
        # 57 Folgen in Staffel 1, bestätigt von Sonarr
        self.assertEqual(self.get("search?query=Naruto%2060")["episode"], {"season": 2, "episode": 3})
        self.assertEqual([item["tmdbId"] for item in self.get("search?query=Sturmwarnung%201998")["items"]], [9002, 9001])
        self.assertEqual(self.get("search?query=Blade%20Runner%202049")["items"][0]["tmdbId"], 9003)

    def test_forgives_typos(self):
        for typed in ("seeungheuer vs kong", "Seeungeheuer vs Kong", "seungeheuer kong", "kong seeungeheuer"):
            self.assertEqual(self.get("search?query=" + urllib.parse.quote(typed))["items"][0]["tmdbId"], 9007, typed)
        # Das eine Wort kennt die Erweiterung aus Jellyfin.
        self.assertEqual(self.get("search?query=Nordlich%20")["items"][0]["tmdbId"], 1001)
        self.assertEqual(self.get("search?query=Nortlicht")["items"][0]["tmdbId"], 1001)
        self.assertEqual(self.get("search?query=Xyzzy%20Quux")["items"], [])

    def test_numbers_belong_to_films_too(self):
        self.assertEqual([item["tmdbId"] for item in self.get("search?query=Flitzer%203")["items"]], [9009])
        self.assertEqual(self.get("search?query=Flitzer%203")["episode"], None)
        self.assertEqual(self.get("search?query=Naruto%2060")["items"][0]["tmdbId"], 46260)

    def test_library_is_marked(self):
        self.assertEqual(self.get("search?query=Nordlicht")["items"][0]["library"], "checked")
        self.world.library[2][2].append({"Id": "e9", "Type": "Movie", "ProviderIds": {"Tmdb": "9001"}})
        self.assertEqual(self.get("movie/9001", "theo")["library"], "unchecked")

    def test_parental_rating(self):
        self.assertEqual(self.ask("GET", "tv/1399", user="kind"), (403, {"code": "forbidden"}))
        self.assertEqual(self.ask("GET", "movie/9004", user="kind")[0], 403)
        self.assertEqual(self.ask("GET", "tv/1399/season/1", user="kind")[0], 403)
        self.assertEqual(self.ask("POST", "resolve", {"type": "movie", "tmdbId": 9003}, "kind")[0], 403)
        self.assertEqual([item["title"] for item in self.get("search?query=Blade%20Runner", "kind")["items"]], [])
        self.assertEqual(self.get("movie/9001", "kind")["title"], "Sturmwarnung")

    # Abspielen

    def test_known_titles_start_at_once(self):
        status, answer = self.ask("POST", "resolve", {"type": "movie", "tmdbId": 1001})
        self.assertEqual((status, answer), (200, {"status": "ready", "itemId": "m1", "isChecked": True}))
        self.assertEqual(self.world.count("/command") + self.world.count("searchTerm"), 0)

    def test_episode_is_found(self):
        wanted = {"type": "tv", "tmdbId": 1399, "tvdbId": 121361, "season": 2, "episode": 5}
        first, second = self.ask("POST", "resolve", wanted)[1], self.ask("POST", "resolve", wanted)[1]
        self.assertEqual(first["requestId"], second["requestId"], "Ein Doppelklick ist ein Auftrag")
        other = self.ask("POST", "resolve", wanted, "theo")[1]
        self.assertNotEqual(first["requestId"], other["requestId"])
        self.assertEqual(self.ask("GET", f"resolve/{first['requestId']}", user="theo")[0], 404, "Fremde Aufträge bleiben fremd")
        # Nela bricht ab, Theo wartet weiter.
        self.assertEqual(self.ask("DELETE", f"resolve/{first['requestId']}")[0], 200)
        answer, seen = self.wait(other["requestId"], "theo")
        self.assertEqual((answer["status"], answer["itemId"]), ("ready", "folge-1399-2-5"))
        self.assertEqual(seen[-1], "ready")
        self.assertEqual(self.world.count("sonarr POST /api/v3/command"), 1)
        self.assertEqual(self.world.count("searchTerm"), 1)
        self.assertEqual(self.world.count('"monitored": true'), 0, "Nichts wird dauerhaft beobachtet")
        self.assertEqual(self.ask("POST", "resolve", wanted)[1]["status"], "ready")
        self.assertEqual(self.world.count("sonarr POST /api/v3/command"), 1, "Gefundenes wird nicht neu gesucht")

    def test_existing_search_integration_is_enough(self):
        self.world.on_search = lambda term: self.world.deliver("movie", 9001)
        answer, _ = self.wait(self.ask("POST", "resolve", {"type": "movie", "tmdbId": 9001})[1]["requestId"])
        self.assertEqual(answer["itemId"], "film-9001")
        self.assertEqual(self.world.count("radarr"), 0)

    def fetching(self):
        """Mit dem Abrufdienst, der selbst sucht."""
        self.world.on_search = self.world.fetches
        jobs = self.server.RequestHandlerClass.app.jobs
        jobs.fetcher, jobs.idle, jobs.grace = entdecken.Fetcher({"ABRUF_URL": simulation.start(self.world, "abruf")[1]}), 0.8, 2

    def test_fetcher_is_asked_for_exactly_this(self):
        self.fetching()
        answer, seen = self.wait(self.ask("POST", "resolve", {"type": "tv", "tmdbId": 1399, "season": 2, "episode": 5})[1]["requestId"])
        self.assertEqual(answer["itemId"], "folge-1399-2-5")
        self.assertIn("checking", seen)
        self.assertEqual(self.world.count("Game of Thrones (2011) S02E05"), 1)
        # Zwei Filme heißen gleich, das Jahr entscheidet.
        twins = [item for item in simulation.MOVIES if sum(other["title"] == item["title"] for other in simulation.MOVIES) > 1]
        self.assertTrue(twins)
        for film in twins:
            answer, _ = self.wait(self.ask("POST", "resolve", {"type": "movie", "tmdbId": film["id"]})[1]["requestId"])
            self.assertEqual(answer["itemId"], f"film-{film['id']}")
        self.assertEqual(self.world.count("/command") + self.world.count("radarr POST") + self.world.count("sonarr POST"), 0, "Radarr und Sonarr fragt nur der Abrufdienst")

    def test_fetcher_without_success_ends_soon(self):
        self.fetching()
        begin = time.time()
        answer, seen = self.wait(self.ask("POST", "resolve", {"type": "tv", "tmdbId": 1399, "season": 1, "episode": 1})[1]["requestId"])
        self.assertEqual((answer["status"], answer["code"]), ("failed", "noSource"))
        self.assertIn("checking", seen)
        self.assertLess(time.time() - begin, 5, "Ist der Abrufdienst fertig, wartet niemand weiter")

    def test_fetcher_counts_like_sonarr(self):
        self.fetching()
        self.server.RequestHandlerClass.app.arr.place = lambda wanted, episodes: (3, 7)
        answer, _ = self.wait(self.ask("POST", "resolve", {"type": "tv", "tmdbId": 1399, "season": 2, "episode": 5})[1]["requestId"])
        self.assertEqual(answer["itemId"], "folge-1399-3-7")

    def test_missing_source_blocks_nothing_else(self):
        wanted = {"type": "tv", "tmdbId": 1399, "season": 1, "episode": 1}
        answer, seen = self.wait(self.ask("POST", "resolve", wanted)[1]["requestId"])
        self.assertEqual((answer["status"], answer["code"]), ("failed", "noSource"))
        self.assertIn("checking", seen)
        again = self.ask("POST", "resolve", wanted)[1]
        self.assertEqual(again["code"], "noSource")
        self.assertGreater(again["retryAfter"], 3000)
        self.assertEqual(self.world.count("sonarr POST /api/v3/command"), 1, "In der Wartezeit wird nicht neu gesucht")
        answer, _ = self.wait(self.ask("POST", "resolve", {**wanted, "episode": 2})[1]["requestId"])
        self.assertEqual(answer["itemId"], "folge-1399-1-2")

    def test_cancel_stops_the_search(self):
        self.world.delivers = False
        id = self.ask("POST", "resolve", {"type": "movie", "tmdbId": 9001})[1]["requestId"]
        self.assertEqual(self.ask("DELETE", f"resolve/{id}")[0], 200)
        self.assertEqual(self.ask("GET", f"resolve/{id}")[0], 404)
        time.sleep(1)
        before = len(self.world.log)
        time.sleep(0.6)
        self.assertEqual(len(self.world.log), before, "Nach dem Abbruch fragt niemand weiter")
        self.assertIn(self.ask("POST", "resolve", {"type": "movie", "tmdbId": 9001})[1]["status"], ("queued", "searching"), "Ein Abbruch ist kein Fehlschlag")

    def test_nobody_asks_anymore(self):
        self.world.delivers = False
        jobs = self.server.RequestHandlerClass.app.jobs
        jobs.patience, jobs.grace = 0.5, 60
        id = self.ask("POST", "resolve", {"type": "movie", "tmdbId": 9001})[1]["requestId"]
        time.sleep(1.5)
        self.assertEqual((jobs.jobs, jobs.requests), ({}, {}), "Ein ausgeschaltetes Gerät lässt keine Suche zurück")
        self.assertEqual(self.ask("GET", f"resolve/{id}")[0], 404)

    def test_nonsense(self):
        for body in ({}, [], {"type": "movie"}, {"type": "tv", "tmdbId": 1399}, {"type": "movie", "tmdbId": "1001"}, {"type": "movie", "tmdbId": True}, {"type": "tv", "tmdbId": 1399, "tvdbId": 78857, "season": 1, "episode": 1}):
            self.assertEqual(self.ask("POST", "resolve", body)[0], 400, body)
        self.assertEqual(self.ask("POST", "resolve", {"type": "movie", "tmdbId": 424242})[0], 404)
        for path in ("movie/abc", "movie/-1", "movie/1/2/3", "../geheim"):
            self.assertIn(self.ask("GET", path)[0], (400, 404), path)
        answer, _ = self.wait(self.ask("POST", "resolve", {"type": "movie", "tmdbId": 9005})[1]["requestId"])
        self.assertEqual(answer["code"], "notAired")
        answer, _ = self.wait(self.ask("POST", "resolve", {"type": "tv", "tmdbId": 1399, "season": 1, "episode": 99})[1]["requestId"])
        self.assertEqual(answer["code"], "unknown")

    def test_nothing_private_in_the_log(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            self.get("search?query=Geheimes")
            self.server.RequestHandlerClass.app.catalog.search = lambda *_: 1 / 0
            self.assertEqual(self.ask("GET", "search?query=Geheimes"), (500, {"code": "error"}))
        self.assertEqual(output.getvalue(), "Fehler: ZeroDivisionError\n")


class Numbers(unittest.TestCase):
    def test_other_seasons_need_a_clear_date(self):
        entries = [{"seasonNumber": 1, "episodeNumber": 5, "airDate": "2002-10-31"}, {"seasonNumber": 2, "episodeNumber": 3, "airDate": "2003-11-26"}]
        episodes = [{"episode": 5, "date": "2003-11-26"}]
        self.assertEqual(entdecken.Arr.match(entries, {"season": 1, "episode": 5}, episodes)["seasonNumber"], 2)
        self.assertIsNone(entdecken.Arr.match([*entries, {**entries[1], "episodeNumber": 4}], {"season": 1, "episode": 5}, episodes))
        self.assertEqual(entdecken.Arr.match(entries, {"season": 1, "episode": 5}, [])["seasonNumber"], 1)


if __name__ == "__main__":
    unittest.main()

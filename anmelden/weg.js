// Entscheidet, wohin eine Anmeldung gehört. Ohne Zugriff auf die Seite, damit es sich prüfen lässt.
'use strict';
const DIENSTE = { 'myanimelist.net': '/v1/oauth2/authorize', 'anilist.co': '/api/v2/oauth/authorize' };
const GILT = 10 * 60 * 1000;

// Nur Geräte im eigenen Netz. Sonst könnte ein fremder Link eine Anmeldung ins Internet schicken.
function istDaheim(ziel) {
  const teile = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3}):(\d{2,5})$/.exec(ziel || '');
  if (!teile) return false;
  const [a, b, c, d, port] = teile.slice(1).map(Number);
  if ([a, b, c, d].some(zahl => zahl > 255) || port < 1024 || port > 65535) return false;
  return a === 10 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31) || (a === 100 && b >= 64 && b <= 127);
}

function istDienst(adresse) {
  try {
    const url = new URL(adresse);
    return url.protocol === 'https:' && !url.port && !url.username && DIENSTE[url.hostname] === url.pathname;
  } catch { return false; }
}

// adresse: die Adresse dieser Seite. gemerkt: was sie sich beim Hinweg gemerkt hat. jetzt: Zeit in Millisekunden.
function weg(adresse, gemerkt, jetzt) {
  const url = new URL(adresse), fragment = new URLSearchParams(url.hash.slice(1)), anfrage = url.searchParams;
  const an = fragment.get('an'), weiter = fragment.get('weiter'), code = fragment.get('code');
  if (an || weiter) {
    if (!istDaheim(an) || !istDienst(weiter) || !/^\d{4}$/.test(code || '')) return { was: 'fehler', text: 'Dieser Link ist unvollständig. Scanne den QR-Code am Fernseher noch einmal.' };
    return { was: 'hin', zu: weiter, merken: { an, code, seit: jetzt } };
  }
  if ((fragment.get('error') || anfrage.get('error'))) return { was: 'fehler', text: 'Du hast die Anmeldung abgebrochen. Starte sie am Gerät neu.' };
  const token = fragment.get('access_token'), antwort = anfrage.get('code');
  if (!token && !antwort) return { was: 'nichts' };
  // AniList schickt alles hinter dem „#“, MyAnimeList hinter dem „?“.
  const text = token ? url.hash.slice(1) : url.search.slice(1);
  if (gemerkt && istDaheim(gemerkt.an) && /^\d{4}$/.test(gemerkt.code) && jetzt - gemerkt.seit < GILT)
    return { was: 'fernseher', zu: `http://${gemerkt.an}/?code=${gemerkt.code}&text=${encodeURIComponent(text)}` };
  return { was: 'app', zu: token ? `pluuuplayer://anilist#${text}` : `pluuuplayer://myanimelist?${text}` };
}
if (typeof module !== 'undefined') module.exports = { weg, istDaheim, istDienst };

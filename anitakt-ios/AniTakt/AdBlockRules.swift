import Foundation
import WebKit

enum AdBlockRules {
    static let homeURL = URL(string: "https://anitakt.tv/")!
    static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

    static let adHostKeywords: [String] = [
        "doubleclick", "googlesyndication", "googleadservices", "google-analytics", "googletagmanager",
        "imasdk.googleapis.com", "2mdn.net", "adnxs.com", "popads", "popcash", "popunder",
        "propellerads", "propellerclick", "monetag", "exoclick", "exosrv", "realsrv", "magsrv",
        "tsyndicate", "juicyads", "trafficjunky", "trafficstars", "adsterra", "highperformanceformat",
        "highcpmgate", "profitablegate", "hilltopads", "clickadu", "clickaine", "admaven", "ad-maven",
        "clksite", "onclickalgo", "onclkds", "onclicka", "alwingulla", "acscdn", "a-ads.com",
        "mgid.com", "adskeeper", "taboola", "outbrain", "revcontent", "bidvertiser", "criteo",
        "pubmatic", "rubiconproject", "openx.net", "adform", "smartadserver", "yieldmo", "bidgear",
        "detroitchicago", "ad-delivery", "adsco.re", "pemsrv", "dtscout", "histats", "mc.yandex.ru",
        "pushwoosh", "onesignal", "pushground", "galaksion", "richads", "evadav", "rollerads",
        "kadam.net", "zeropark", "adspyglass", "asg.vid", "hotjar", "clarity.ms", "connect.facebook.net",
        "scorecardresearch", "quantserve", "amung.us", "cloudflareinsights", "amazon-adsystem",
        "moatads", "adsrvr.org", "casalemedia", "indexww", "lijit", "sharethrough", "teads.tv",
        "zedo.com", "infolinks", "betterbanners", "bebi.com", "adxpansion", "plugrush",
        "ero-advertising", "adnium", "trafficfactory", "traffichunt", "chaturbate", "stripchat",
        "bongacams", "livejasmin", "bet365", "1xbet", "stake.com", "nordvpn", "cyberghostvpn",
        "surfshark", "brndly.net", "rtmark.net", "wayfarer.pro", "tzegilo.com", "whourq.com",
        "jwpltx.com", "vidazoo", "springserve", "spotxchange", "spotx.tv", "connatix", "aniview",
        "primis.tech", "lkqd.net", "cedato", "streamrail", "playwire", "nitropay", "ezoic",
        "mediavine", "33across", "triplelift", "sovrn", "gumgum", "kargo", "undertone", "media.net",
        "smartclip", "innovid", "flashtalking", "serving-sys", "adroll", "zemanta"
    ]

    static let knownHosterKeywords: [String] = [
        "voe", "vidmoly", "filemoon", "byse", "ico3c", "vidoza", "videzz",
        "dood", "d000", "ds2play", "myvidplay", "streamtape", "stape",
        "luluvdo", "mixdrop", "supervideo", "upstream", "mp4upload",
        "sibnet", "veev", "goodstream", "speedfiles", "loadx", "bigwarp",
        "streamwish", "earnvids", "vidhide", "filelions", "rpmvid", "upns",
        "gupload", "vidara"
    ]

    static func isAnitaktHost(_ host: String) -> Bool {
        let h = host.lowercased().replacingOccurrences(of: "www.", with: "")
        return h == "anitakt.tv" || h.hasSuffix(".anitakt.tv")
    }

    static func isVerificationHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h.contains("ddos-guard") ||
            h.contains("altcha") ||
            h.contains("challenges.cloudflare.com") ||
            h.contains("hcaptcha.com") ||
            h.contains("recaptcha.net")
    }

    static func isKnownHosterHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return knownHosterKeywords.contains { h.contains($0) }
    }

    static func isAdURL(_ url: URL) -> Bool {
        let abs = url.absoluteString.lowercased()
        let host = (url.host ?? "").lowercased()
        if isAnitaktHost(host) || isVerificationHost(host) { return false }
        if adHostKeywords.contains(where: { host.contains($0) }) { return true }
        let badPaths = ["/pagead/", "/popunder", "/pop.js", "/ads.js", "/vast.xml", "/vpaid", "/vmap", "ima3.js", "/apu.php", "/get_ads", "/adtag", "/ad-tag", "/banners/", "/creatives/"]
        return badPaths.contains(where: { abs.contains($0) })
    }

    static func isDirectPlayableStreamURL(_ urlString: String) -> Bool {
        let low = urlString.lowercased()
        guard low.hasPrefix("https://") || low.hasPrefix("http://"),
              let url = URL(string: urlString),
              let host = url.host?.lowercased() else { return false }
        if isAnitaktHost(host) || isVerificationHost(host) { return false }
        if isAdURL(url) { return false }

        let badHints = [
            "vast", "vpaid", "preroll", "midroll", "advert", "ad_break", "adbreak",
            "promo", "preview", "thumb", "thumbnail", "trailer", "teaser",
            "test-videos", "bigbuckbunny", "sample", "banner", "commercial", "intro_ad"
        ]
        if badHints.contains(where: { low.contains($0) }) { return false }

        let path = url.path.lowercased()
        if path.hasSuffix(".m3u8") || low.contains(".m3u8?") { return true }
        if (path.hasSuffix(".mp4") || low.contains(".mp4?") || path.hasSuffix(".mkv") || path.hasSuffix(".webm")) &&
            !path.contains("/gif") && !path.contains("logo") && !path.contains("icon") {
            return true
        }
        return false
    }

    /// Native WebKit Content Blocker JSON (compiled in C++ by WebKit for zero-lag ad blocking across all iframes)
    static func buildContentRuleListJSON() -> String {
        var rules: [[String: Any]] = []

        // Block all curated ad/tracker/VAST/popunder domains on third-party loads
        for kw in adHostKeywords {
            let escaped = NSRegularExpression.escapedPattern(for: kw)
            rules.append([
                "trigger": [
                    "url-filter": "^https?://[^/]*\(escaped)[^/]*/",
                    "unless-domain": ["*anitakt.tv", "*ddos-guard.net", "*cloudflare.com", "*hcaptcha.com"]
                ],
                "action": ["type": "block"]
            ])
        }

        // Block VAST/VMAP/IMA/popunder/banner path patterns on third-party hosts
        let pathPatterns = [
            "^https?://.*/pagead/",
            "^https?://.*/popunder",
            "^https?://.*/pop\\.js",
            "^https?://.*/ads\\.js",
            "^https?://.*/vast\\.xml",
            "^https?://.*/vpaid",
            "^https?://.*/vmap",
            "^https?://.*ima3\\.js",
            "^https?://.*/apu\\.php",
            "^https?://.*/get_ads",
            "^https?://.*/adtag",
            "^https?://.*/ad-tag",
            "^https?://.*/banners/",
            "^https?://.*/creatives/",
            "^https?://.*(300x250|728x90|320x50|160x600)"
        ]
        for pattern in pathPatterns {
            rules.append([
                "trigger": [
                    "url-filter": pattern,
                    "unless-domain": ["*anitakt.tv", "*ddos-guard.net", "*cloudflare.com", "*hcaptcha.com"]
                ],
                "action": ["type": "block"]
            ])
        }

        // Cosmetic CSS hiding for standard ad containers
        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "css-display-none",
                "selector": "ins.adsbygoogle, .adsbygoogle, [id^='google_ads'], [id*='ad-banner'], [class*='ad-banner'], [class*='ad_banner'], [class*='ad-slot'], [id*='ad-slot'], .advertisement, .ad-container, .ad-wrapper, .sticky-ad, .exo-ad, .popunder, .vpn-banner, .vpn-notice, .promo-banner, .sponsor-banner"
            ]
        ])

        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    /// Injected into main frame AND all cross-origin hoster iframes (documentStart)
    static let allFramesProtectionScript: String = """
    (function() {
        try {
            // 1. Permanently neutralize JS popups & popunders
            try {
                Object.defineProperty(window, 'open', {
                    configurable: false,
                    writable: false,
                    value: function() { return null; }
                });
            } catch (e) {
                window.open = function() { return null; };
            }

            var isAnitakt = /(^|\\.)anitakt\\.tv$/i.test(location.hostname || '');

            // 2. Neutralize _blank links and third-party ad clicks on AniTakt
            document.addEventListener('click', function(ev) {
                try {
                    var a = ev.target && ev.target.closest ? ev.target.closest('a') : null;
                    if (a) {
                        if (a.target === '_blank') a.removeAttribute('target');
                        var href = (a.getAttribute('href') || '').toLowerCase();
                        if (isAnitakt && href.indexOf('http') === 0 && href.indexOf('anitakt.tv') === -1 && href.indexOf('/embed') === -1 && href.indexOf('/r?') === -1) {
                            ev.preventDefault();
                            ev.stopImmediatePropagation();
                            return false;
                        }
                    }
                } catch (e) {}
            }, true);

            // 3. On external video hoster iframes: capture real .m3u8/.mp4 stream for native ad-free AVPlayer handoff
            if (!isAnitakt) {
                var notified = {};
                function reportStream(rawUrl) {
                    try {
                        if (!rawUrl || typeof rawUrl !== 'string') return;
                        var u = rawUrl;
                        if (u.indexOf('//') === 0) u = 'https:' + u;
                        else if (u.indexOf('http') !== 0) u = new URL(u, location.href).href;
                        var low = u.toLowerCase();
                        if (low.indexOf('anitakt.tv') !== -1 || low.indexOf('ddos-guard') !== -1 || low.indexOf('altcha') !== -1 || low.indexOf('vast') !== -1 || low.indexOf('preroll') !== -1 || low.indexOf('advert') !== -1 || low.indexOf('preview') !== -1 || low.indexOf('thumb') !== -1) return;
                        var isHls = low.indexOf('.m3u8') !== -1;
                        var isMp4 = low.indexOf('.mp4') !== -1 && low.indexOf('.mp4.js') === -1;
                        if (!isHls && !isMp4) return;
                        if (notified[u]) return;
                        notified[u] = true;
                        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.streamDetected) {
                            window.webkit.messageHandlers.streamDetected.postMessage({
                                url: u,
                                referer: location.href,
                                origin: location.origin || ''
                            });
                        }
                    } catch (e) {}
                }

                // Hook fetch
                var origFetch = window.fetch;
                if (origFetch) {
                    window.fetch = function(input, init) {
                        try {
                            var u = (typeof input === 'string') ? input : (input && input.url);
                            reportStream(u);
                        } catch (e) {}
                        return origFetch.apply(this, arguments);
                    };
                }

                // Hook XMLHttpRequest
                var origOpen = XMLHttpRequest.prototype.open;
                XMLHttpRequest.prototype.open = function(method, url) {
                    try { reportStream(url); } catch (e) {}
                    return origOpen.apply(this, arguments);
                };

                // Hook HTMLMediaElement.play so native AVPlayer takes over cleanly
                var origPlay = HTMLMediaElement.prototype.play;
                HTMLMediaElement.prototype.play = function() {
                    try {
                        var src = this.currentSrc || this.src || '';
                        if (src) reportStream(src);
                    } catch (e) {}
                    return origPlay.apply(this, arguments);
                };
            }

            // 4. Clean ad overlays & web tap highlight once DOM is ready
            function cleanDom() {
                try {
                    if (!document.getElementById('at-ios-style')) {
                        var st = document.createElement('style');
                        st.id = 'at-ios-style';
                        st.textContent = 'html, body { -webkit-tap-highlight-color: transparent !important; }';
                        (document.head || document.documentElement).appendChild(st);
                    }
                    var blanks = document.querySelectorAll('a[target="_blank"]');
                    for (var b = 0; b < blanks.length; b++) blanks[b].removeAttribute('target');

                    if (isAnitakt) return;
                    var vw = window.innerWidth || 0;
                    var vh = window.innerHeight || 0;
                    if (vw < 100 || vh < 100) return;
                    var nodes = document.querySelectorAll('div, a, section, span');
                    for (var i = 0; i < nodes.length; i++) {
                        var el = nodes[i];
                        var idCls = ((el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '')).toLowerCase();
                        if (idCls.indexOf('ddos') !== -1 || idCls.indexOf('captcha') !== -1 || idCls.indexOf('altcha') !== -1 || idCls.indexOf('challenge') !== -1 || idCls.indexOf('plyr') !== -1 || idCls.indexOf('jw-') !== -1 || idCls.indexOf('vjs-') !== -1 || idCls.indexOf('video') !== -1 || idCls.indexOf('control') !== -1) {
                            continue;
                        }
                        var cs = window.getComputedStyle(el);
                        if (!cs || (cs.position !== 'fixed' && cs.position !== 'absolute')) continue;
                        var z = parseInt(cs.zIndex, 10);
                        if (isNaN(z) || z < 999) continue;
                        var rect = el.getBoundingClientRect();
                        if (rect.width >= vw * 0.7 && rect.height >= vh * 0.7) {
                            if (!el.querySelector('video, iframe, canvas, input, form')) {
                                var txt = (el.innerText || '').trim();
                                if (txt.length < 40) {
                                    el.style.setProperty('display', 'none', 'important');
                                    el.style.setProperty('pointer-events', 'none', 'important');
                                }
                            }
                        }
                    }
                } catch (e) {}
            }

            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', cleanDom);
            } else {
                cleanDom();
            }
            setInterval(cleanDom, 1500);
        } catch (e) {}
    })();
    """
}

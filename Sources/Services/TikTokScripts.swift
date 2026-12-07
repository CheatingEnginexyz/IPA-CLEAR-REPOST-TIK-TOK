import Foundation

enum TikTokScripts {
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// Injected at document start to capture TikTok Web internal API payloads for reposts and user profile.
    static let networkHookJS = #"""
    (function() {
        if (window.__fluxHookInstalled) return;
        window.__fluxHookInstalled = true;

        function post(payload) {
            try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tiktokBridge) {
                    window.webkit.messageHandlers.tiktokBridge.postMessage(payload);
                }
            } catch (_) {}
        }

        function extractItemsFromPayload(json) {
            if (!json || typeof json !== 'object') return null;
            const list = json.itemList || json.items || json.aweme_list || (json.data && (json.data.itemList || json.data.items));
            if (!Array.isArray(list)) return null;

            const mapped = [];
            for (const item of list) {
                if (!item) continue;
                const id = String(item.id || item.aweme_id || '');
                if (!id) continue;
                const author = item.author || {};
                const uniqueId = String(author.uniqueId || author.unique_id || '');
                const nickname = String(author.nickname || '');
                const desc = String(item.desc || '');
                const video = item.video || {};
                const cover = String(video.cover || video.originCover || video.dynamicCover || '');
                const isPhoto = Boolean(item.imagePost);
                const pathType = isPhoto ? 'photo' : 'video';
                const videoUrl = uniqueId
                    ? `https://www.tiktok.com/@${uniqueId}/${pathType}/${id}`
                    : `https://www.tiktok.com/@/video/${id}`;
                mapped.push({
                    id,
                    videoUrl,
                    authorUniqueId: uniqueId,
                    authorNickname: nickname,
                    caption: desc,
                    coverUrl: cover
                });
            }

            return {
                type: 'repostBatch',
                items: mapped,
                hasMore: Boolean(json.hasMore || json.has_more),
                cursor: String(json.cursor || '0')
            };
        }

        function inspectJsonResponse(url, text) {
            try {
                if (!url || !text) return;
                const lowerUrl = url.toLowerCase();
                if (lowerUrl.includes('repost') && lowerUrl.includes('list')) {
                    const json = JSON.parse(text);
                    const batch = extractItemsFromPayload(json);
                    if (batch) post(batch);
                } else if (lowerUrl.includes('/api/user/detail') || lowerUrl.includes('passport/web/account/info')) {
                    const json = JSON.parse(text);
                    const user = (json.userInfo && json.userInfo.user) || json.data || json.user;
                    if (user && (user.uniqueId || user.screen_name || user.username)) {
                        post({
                            type: 'authInfo',
                            loggedIn: true,
                            username: String(user.uniqueId || user.screen_name || user.username || ''),
                            secUid: String(user.secUid || user.sec_user_id || '')
                        });
                    }
                } else if (lowerUrl.includes('repost') && (lowerUrl.includes('delete') || lowerUrl.includes('remove') || lowerUrl.includes('create') || lowerUrl.includes('action'))) {
                    const json = JSON.parse(text);
                    post({
                        type: 'repostActionResponse',
                        url: url,
                        statusCode: json.statusCode ?? json.status_code ?? -1,
                        statusMsg: String(json.statusMsg || json.status_msg || '')
                    });
                }
            } catch (_) {}
        }

        const origFetch = window.fetch;
        if (origFetch) {
            window.fetch = async function(...args) {
                const res = await origFetch.apply(this, args);
                try {
                    const reqUrl = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url) || '';
                    const lower = reqUrl.toLowerCase();
                    if (lower.includes('repost') || lower.includes('/api/user/detail') || lower.includes('passport/web/account/info')) {
                        res.clone().text().then(t => inspectJsonResponse(reqUrl, t)).catch(() => {});
                    }
                } catch (_) {}
                return res;
            };
        }

        const origOpen = XMLHttpRequest.prototype.open;
        const origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
            this.__fluxUrl = String(url || '');
            return origOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function() {
            this.addEventListener('load', function() {
                try {
                    const u = (this.__fluxUrl || '').toLowerCase();
                    if (u.includes('repost') || u.includes('/api/user/detail') || u.includes('passport/web/account/info')) {
                        if (typeof this.responseText === 'string') {
                            inspectJsonResponse(this.__fluxUrl, this.responseText);
                        }
                    }
                } catch (_) {}
            });
            return origSend.apply(this, arguments);
        };
    })();
    """#

    /// Checks whether the user is currently logged into TikTok and extracts username + secUid.
    static let checkAuthJS = #"""
    (function() {
        let username = '';
        let secUid = '';
        let loggedIn = false;

        try {
            const rehydrateEl = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
            if (rehydrateEl && rehydrateEl.textContent) {
                const data = JSON.parse(rehydrateEl.textContent);
                const scope = data['__DEFAULT_SCOPE__'] || {};
                const appCtx = scope['webapp.app-context'] || {};
                if (appCtx.user && appCtx.user.uniqueId) {
                    username = String(appCtx.user.uniqueId);
                    secUid = String(appCtx.user.secUid || '');
                    loggedIn = true;
                }
            }
        } catch (_) {}

        if (!username) {
            try {
                const sigiEl = document.getElementById('SIGI_STATE');
                if (sigiEl && sigiEl.textContent) {
                    const sigi = JSON.parse(sigiEl.textContent);
                    const user = sigi.AppContext && sigi.AppContext.user;
                    if (user && user.uniqueId) {
                        username = String(user.uniqueId);
                        secUid = String(user.secUid || '');
                        loggedIn = true;
                    }
                }
            } catch (_) {}
        }

        if (!username) {
            const profileLink = document.querySelector('[data-e2e="nav-profile"] a[href*="/@"], a[data-e2e="nav-profile"][href*="/@"], [data-e2e="profile-icon"] a[href*="/@"]');
            if (profileLink) {
                const href = profileLink.getAttribute('href') || '';
                const m = href.match(/\/@([A-Za-z0-9_.]+)/);
                if (m && m[1]) {
                    username = m[1];
                    loggedIn = true;
                }
            }
        }

        const hasCaptcha = Boolean(
            document.querySelector('#captcha-verify-image, [id*="captcha"], .captcha_verify_container, iframe[src*="captcha"]')
        );

        const isLoginPage = location.pathname.startsWith('/login');
        if (!loggedIn && !isLoginPage && document.cookie.includes('sessionid=')) {
            loggedIn = true;
        }

        return JSON.stringify({
            loggedIn,
            username,
            secUid,
            url: location.href,
            hasCaptcha
        });
    })();
    """#

    /// Finds and clicks the Reposts tab on the profile page, scrapes visible repost links, and scrolls down.
    static let scanRepostsStepJS = #"""
    (function() {
        const hasCaptcha = Boolean(
            document.querySelector('#captcha-verify-image, [id*="captcha"], .captcha_verify_container, iframe[src*="captcha"]')
        );
        if (hasCaptcha) {
            return JSON.stringify({ hasCaptcha: true, tabFound: false, tabClicked: false, items: [], atBottom: false });
        }

        let tabEl = document.querySelector('[data-e2e="repost-tab"], [data-e2e*="repost-tab"], [data-e2e*="repost"]');
        if (!tabEl) {
            const candidates = Array.from(document.querySelectorAll('[role="tab"], p, span, div, button'));
            tabEl = candidates.find(el => {
                const txt = (el.textContent || '').trim().toLowerCase();
                if (!txt || txt.length > 30) return false;
                return txt === 'reposts' || txt === 'reposted' || txt === 'đăng lại' || txt === 'bài đăng lại';
            }) || null;
        }

        let tabClicked = false;
        if (tabEl) {
            const ariaSelected = tabEl.getAttribute('aria-selected');
            const isTabActive = ariaSelected === 'true' ||
                (tabEl.closest('[role="tab"]') && tabEl.closest('[role="tab"]').getAttribute('aria-selected') === 'true');
            if (!isTabActive) {
                const clickable = tabEl.closest('[role="tab"], button, a') || tabEl;
                clickable.click();
                tabClicked = true;
            }
        }

        const itemContainers = Array.from(document.querySelectorAll(
            '[data-e2e="user-repost-item"], [data-e2e="user-repost-item-list"] [data-e2e="user-post-item"]'
        ));
        let links = [];
        if (itemContainers.length > 0) {
            for (const c of itemContainers) {
                const a = c.querySelector('a[href*="/video/"], a[href*="/photo/"]');
                if (a) links.push({ a, container: c });
            }
        } else {
            const feedRoot = document.querySelector('[data-e2e="user-repost-item-list"]') || document.querySelector('[data-e2e="user-post-item-list"]') || document;
            const anchors = Array.from(feedRoot.querySelectorAll('a[href*="/video/"], a[href*="/photo/"]'));
            for (const a of anchors) {
                links.push({ a, container: a.closest('[data-e2e]') || a.parentElement });
            }
        }

        const items = [];
        const seen = new Set();
        for (const entry of links) {
            const href = entry.a.getAttribute('href') || '';
            const match = href.match(/\/@([^/?#]+)\/(video|photo)\/(\d+)/) || href.match(/\/(video|photo)\/(\d+)/);
            if (!match) continue;
            const id = match.length === 4 ? match[3] : match[2];
            if (!id || seen.has(id)) continue;
            seen.add(id);

            const authorUniqueId = match.length === 4 ? match[1] : '';
            const fullUrl = href.startsWith('http') ? href : `https://www.tiktok.com${href}`;
            const img = entry.container ? entry.container.querySelector('img') : null;
            const alt = img ? (img.getAttribute('alt') || '') : '';
            const src = img ? (img.getAttribute('src') || '') : '';

            items.push({
                id,
                videoUrl: fullUrl.split('?')[0],
                authorUniqueId,
                authorNickname: '',
                caption: alt,
                coverUrl: src
            });
        }

        const prevY = window.scrollY;
        const maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
        window.scrollBy({ top: 900, behavior: 'smooth' });
        const atBottom = maxY > 0 && prevY >= maxY - 24;

        return JSON.stringify({
            hasCaptcha: false,
            tabFound: Boolean(tabEl),
            tabClicked,
            items,
            scrollY: prevY,
            scrollHeight: document.documentElement.scrollHeight,
            atBottom
        });
    })();
    """#

    /// Runs on a single video page to un-repost it (direct button or Share popover).
    /// Designed for WKWebView.callAsyncJavaScript (returns a JSON string).
    static let removeCurrentRepostAsyncJS = #"""
    const sleep = (ms) => new Promise(r => setTimeout(r, ms));

    function hasCaptcha() {
        return Boolean(
            document.querySelector('#captcha-verify-image, [id*="captcha"], .captcha_verify_container, iframe[src*="captcha"]')
        );
    }

    function isUnavailable() {
        const bodyText = (document.body && document.body.innerText || '').toLowerCase();
        return bodyText.includes('video currently unavailable') ||
               bodyText.includes('couldn\'t find this video') ||
               bodyText.includes('video hiện không khả dụng');
    }

    function textOf(el) {
        if (!el) return '';
        return [
            el.innerText || '',
            el.textContent || '',
            el.getAttribute('aria-label') || '',
            el.getAttribute('title') || '',
            el.getAttribute('data-e2e') || ''
        ].join(' ').trim().toLowerCase();
    }

    function isRemoveLabel(str) {
        return str.includes('remove repost') ||
               str.includes('bỏ đăng lại') ||
               str.includes('hủy đăng lại') ||
               str.includes('xóa bài đăng lại') ||
               str.includes('undo repost');
    }

    function isRepostAddLabel(str) {
        return (str === 'repost' || str.includes('repost this video') || str.includes('đăng lại video này')) &&
               !isRemoveLabel(str);
    }

    // Wait briefly for action bar hydration
    for (let i = 0; i < 12; i++) {
        if (hasCaptcha()) {
            return JSON.stringify({ status: 'captcha', detail: 'Phát hiện xác minh Captcha' });
        }
        if (isUnavailable()) {
            return JSON.stringify({ status: 'already_removed', detail: 'Video không còn khả dụng' });
        }
        const ready = document.querySelector('[data-e2e="repost-icon"], [data-e2e="video-share-repost"], [data-e2e="share-icon"], [data-e2e="browse-share"], button[aria-label*="repost" i], button[aria-label*="Share" i]');
        if (ready) break;
        await sleep(300);
    }

    if (hasCaptcha()) {
        return JSON.stringify({ status: 'captcha', detail: 'Phát hiện xác minh Captcha' });
    }

    // Step 1: Direct remove-repost button on page
    const directCandidates = Array.from(document.querySelectorAll(
        '[data-e2e="repost-icon"], [data-e2e="video-share-repost"], button[aria-label*="repost" i], button[aria-label*="đăng lại" i], [role="button"]'
    ));

    for (const el of directCandidates) {
        const info = textOf(el);
        const pressed = el.getAttribute('aria-pressed') === 'true';
        if (isRemoveLabel(info) || (info.includes('repost') && pressed)) {
            el.click();
            await sleep(800);
            return JSON.stringify({ status: 'removed', detail: 'Đã nhấn nút Bỏ đăng lại trực tiếp' });
        }
    }

    // Step 2: Open Share menu and locate "Remove repost" / "Bỏ đăng lại"
    const shareBtn = document.querySelector(
        '[data-e2e="share-icon"], [data-e2e="browse-share"], button[aria-label*="Share" i], button[aria-label*="Chia sẻ" i]'
    );

    if (shareBtn) {
        shareBtn.click();
        await sleep(550);

        const menuTargets = Array.from(document.querySelectorAll(
            '[data-e2e="video-share-repost"], [data-e2e*="repost"], a, button, [role="menuitem"], [role="button"], div, span'
        ));

        for (const el of menuTargets) {
            const info = textOf(el);
            if (isRemoveLabel(info)) {
                const clickable = el.closest('button, a, [role="menuitem"], [role="button"]') || el;
                clickable.click();
                await sleep(800);
                return JSON.stringify({ status: 'removed', detail: 'Đã bỏ đăng lại qua menu Chia sẻ' });
            }
        }

        // Check if Share menu has "Repost" (meaning it's already un-reposted)
        for (const el of menuTargets) {
            const info = textOf(el);
            if (isRepostAddLabel(info)) {
                return JSON.stringify({ status: 'already_removed', detail: 'Video này hiện không còn trạng thái đăng lại' });
            }
        }
    }

    // Step 3: Fallback check if direct repost icon exists in active yellow/accent state
    const repostIcon = document.querySelector('[data-e2e="repost-icon"]');
    if (repostIcon) {
        const btn = repostIcon.closest('button, [role="button"]') || repostIcon;
        const txt = textOf(btn);
        if (txt.includes('reposted') || txt.includes('đã đăng lại')) {
            btn.click();
            await sleep(800);
            return JSON.stringify({ status: 'removed', detail: 'Đã bỏ đăng lại qua biểu tượng Repost' });
        }
    }

    return JSON.stringify({ status: 'not_found', detail: 'Không tìm thấy nút Bỏ đăng lại (có thể giao diện thay đổi hoặc chưa đăng nhập)' });
    """#
}

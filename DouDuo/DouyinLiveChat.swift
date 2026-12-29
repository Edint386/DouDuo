// 直播弹幕：后台开一个看不见的直播间网页（电脑版），让抖音页面自己连 WebSocket（签名 / 协议跟着官方走，不逆向）。
// 网页收到的原始弹幕数据（WebSocket 帧、im/fetch 回包）在页面里截下来交给 Swift 解（DYLiveIM），
// 礼物（带图）、表情、进场、点赞、关注都能原生显示。截不到时退回读页面渲染出来的聊天文字（只有文字）。
import SwiftUI
import WebKit

/// WKScriptMessageHandler 会强持有处理者：用弱引用转一手，网页拆掉时 DYLiveChat 能正常释放
private final class DYWeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// 直播间账号模式：游客模式下弹幕页用独立存储，不带任何登录 cookie，也不允许点赞/发言。
enum DYLiveAccountMode {
    static let key = "douyin_live_guest_v1"
    static var isGuest: Bool { UserDefaults.standard.bool(forKey: key) }
}

@MainActor
final class DYLiveChat: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    @Published private(set) var messages: [DYLiveIMEvent] = []
    /// 进场 / 点赞：官方只在聊天区底下滚一行、不断被下一条替换，不进聊天列表（不然全是「xx 来了」）
    @Published private(set) var ticker: DYLiveIMEvent?
    /// 头部：本场点赞、在线人数、前三名观众头像（随弹幕数据一起来）
    @Published private(set) var stats = DYLiveRoomStats()
    /// 已经截到网页的原始弹幕数据：之后不再读页面文字（避免同一条出现两遍）
    private var imActive = false
    private var imFirstAt: TimeInterval?
    #if DEBUG
    private var imShapeLogged: [String: Int] = [:]
    #endif
    private var imMethodCounts: [String: Int] = [:]
    private var imEventCounts: [String: Int] = [:]
    /// 官网输入框的状态：登录墙 / 禁言这类限制要跟「还在加载」区分开，不能一直显示「连接中」
    enum Composer: Equatable {
        case loading
        case ready
        /// 官网页面在未登录时不渲染输入框
        case loginRequired
        /// 页面给出了发言限制（禁言、评论关闭等）
        case unavailable(String)
    }
    @Published private(set) var composer: Composer = .loading
    /// 这个会话能不能原生直发：能的话完全不依赖官网输入框有没有渲染出来
    @Published private(set) var canSendNatively = false
    private(set) var web: WKWebView
    /// 游客模式：弹幕页用独立的非持久化存储，不带登录 cookie；点赞 / 发言一律关闭
    private(set) var guest = DYLiveAccountMode.isGuest
    /// 换了 WebView 实例（切换账号模式）时自增，宿主据此重新挂载
    @Published private(set) var webGeneration = 0
    private var timer: Timer?
    private var room: String?
    /// 网页里拿到的数字 room_id（原生发言要用它，URL 末尾那串是 web_rid）
    private var nativeRoomID: String?
    private var nativeRoomFor: String?
    private var openedAt = ProcessInfo.processInfo.systemUptime
    private var composerLogged = false
    private var seq = 0
    private var ticks = 0
    private var generation = UUID()

    override init() {
        web = Self.makeWeb(guest: guest, delegate: nil)
        super.init()
        adopt(web)
    }

    private static func makeWeb(guest: Bool, delegate: WKNavigationDelegate?) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        // 游客模式不碰 App 的登录存储：独立、非持久化，页面看不到任何 cookie
        cfg.websiteDataStore = guest ? .nonPersistent() : .default()
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.allowsInlineMediaPlayback = true
        // 直播间页面会自己拉流播放：一律掐掉，只要聊天区
        cfg.userContentController.addUserScript(WKUserScript(source: Self.noMediaJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // 截网页收到的原始弹幕数据：必须抢在页面脚本建 WebSocket 之前装上
        cfg.userContentController.addUserScript(WKUserScript(source: Self.imHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        DYKeyStateProbe.install(in: cfg, tag: "livechat")
        DYLogoutBlock.install(in: cfg)
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: cfg)
        w.customUserAgent = DouyinWeb.userAgent
        w.navigationDelegate = delegate
        return w
    }

    private func adopt(_ w: WKWebView) {
        web = w
        w.navigationDelegate = self
        w.configuration.userContentController.removeScriptMessageHandler(forName: Self.imHandler)
        w.configuration.userContentController.add(DYWeakScriptHandler(self), name: Self.imHandler)
        Self.installLeanRules(on: w)
        webGeneration += 1
    }

    /// 切换游客模式。存储只在 WebView 创建时能定，所以整个换一个实例。
    /// 返回 true 表示 WebView 被换掉了，调用方要重新 open 当前房间。
    @discardableResult
    func setGuest(_ on: Bool) -> Bool {
        guard on != guest else { return false }
        guest = on
        UserDefaults.standard.set(on, forKey: DYLiveAccountMode.key)
        DYLiveModel.log("DDCHAT guest=\(on ? 1 : 0)")
        // 切换即作废没发出去的攒赞：不能把上一个登录态窗口里的赞带到新会话
        pendingLikes = 0
        likeFlushTask?.cancel()
        likeFlushTask = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: Self.imHandler)
        close()
        adopt(Self.makeWeb(guest: on, delegate: self))
        return true
    }

    /// 评论区只读聊天文字：直播间页面的图片、字体、视频、音频一律不下载。
    /// 规则编译一次后缓存；编译完成前的第一次加载不受影响，之后的加载都带规则。
    private static let leanRules = """
    [{"trigger":{"url-filter":".*","resource-type":["image","font","media"]},"action":{"type":"block"}}]
    """
    private static func installLeanRules(on web: WKWebView) {
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "dd-live-chat-lean-v1", encodedContentRuleList: leanRules) { list, _ in
            guard let list else { return }
            DispatchQueue.main.async { web.configuration.userContentController.add(list) }
        }
    }

    /// 当前已加载（或正在加载）的直播间 webRid。预热过同一间时，进房不用再等一遍。
    var loadedRoom: String? { room }

    func open(_ webRid: String) {
        guard !webRid.isEmpty, webRid != room else { return }
        generation = UUID()
        room = webRid
        openedAt = ProcessInfo.processInfo.systemUptime
        composerLogged = false
        DYLiveModel.log("DDCHAT_OPEN room=\(webRid)")
        composer = .loading
        nativeRoomID = nil
        nativeRoomFor = nil
        messages = []
        ticker = nil
        stats = DYLiveRoomStats()
        imActive = false
        imFirstAt = nil
        imMethodCounts.removeAll()
        imEventCounts.removeAll()
        ticks = 0
        web.load(URLRequest(url: URL(string: "https://live.douyin.com/\(webRid)")!))
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        if guest {
            canSendNatively = false
            return
        }
        let token = generation
        Task { [weak self] in
            let logged = await DYNativeCookies.loggedIn()
            let ok = DYNative.enabled && DYNative.liveWriteEnabled && logged
            guard let self, self.generation == token, !self.guest else { return }
            self.canSendNatively = ok
        }
    }

    /// 在官网编辑器提交，并等待 /webcast/room/chat/ 的真实业务确认；不自动重试。
    func send(_ text: String) async -> String? {
        if guest || DYLiveAccountMode.isGuest { return "游客模式下不能发言" }
        guard let targetRoom = room else { return "评论区连接中，请稍后再试" }
        let token = generation
        // 先走原生直发（跟发评论同一套签名），失败再回到网页里由官方编辑器提交
        if DYNative.enabled, DYNative.liveWriteEnabled, let rid = await resolveNativeRoomID() {
            guard generation == token, !DYLiveAccountMode.isGuest else { return "直播间或观看模式已切换，已取消发言" }
            let outcome = await DYNative.sendLiveChat(roomID: rid, webRID: targetRoom, content: text)
            guard room == targetRoom, generation == token else {
                return "直播间已切换，原发言结果未确认，请勿连续重发"
            }
            switch outcome {
            case .sent(let id):
                DYLiveModel.log("DDSEND live via=native state=sent messageID=\(id ?? "-")")
                return nil
            case .rejected(let code, let msg):
                // 明确被拒 = 没发出去，可以安全回落网页；网页那边的拒绝理由更贴近用户
                DYLiveModel.log("DDSEND live via=native state=rejected code=\(code) message=\(msg ?? "-")")
                if code == 20003 {
                    // 会话没登录（或登录态过期）：直接告诉用户，不再去网页里白跑一遍
                    composer = .loginRequired
                    canSendNatively = false
                    return "直播发言需要先登录"
                }
            case .unknown(let why):
                // 结果不明时绝不回落：原生其实可能已经发出去了，再发一次就是刷屏
                DYLiveModel.log("DDSEND live via=native state=unknown why=\(why)")
                return "发言结果未确认，请先看聊天区核对，勿连续重发"
            case .unavailable(let why):
                DYLiveModel.log("DDSEND live via=native state=unavailable why=\(why)")
            }
        }
        do {
            guard generation == token, !DYLiveAccountMode.isGuest else { return "直播间或观看模式已切换，已取消发言" }
            let raw = try await web.callAsyncJavaScript(Self.sendJS, arguments: ["text": text], contentWorld: .page)
            guard room == targetRoom, generation == token else { return "直播间已切换，原发言结果未确认，请勿连续重发" }
            guard let string = raw as? String, let data = string.data(using: .utf8),
                  let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let state = result["state"] as? String else { return "未收到发言确认，请勿连续重发" }
            DYLiveModel.log("DDSEND live state=\(state) code=\(result["code"] ?? "-") messageID=\(result["messageID"] ?? "-") hint=\(result["hint"] ?? "-")")
            if state == "sent" { return nil }
            return result["message"] as? String ?? "直播发言尚未确认，输入内容已保留，请勿连续重发"
        } catch {
            DYLiveModel.log("DDSEND live javascript-error")
            return "直播网页执行失败，发言结果未确认，请勿连续重发"
        }
    }

    /// 直播间点赞（双击屏幕）。官网同款：连点不限次数，点一下记一个、短暂攒一下合并成 count 一起发（官网 count 就是这么来的）。
    /// 每次双击都立刻返回，不等网络；点赞本身没有文字内容，发失败也只是少几个赞，所以：
    /// 失败一律静默（房间号还没取到、平台说手速太快、结果不明都不弹、不重发），只有明确没登录才提示一次。
    private var pendingLikes = 0
    private var likeFlushTask: Task<Void, Never>?
    private var likeBusy = false
    private var loginHintShownFor: String?
    /// 返回需要给用户看的提示（目前只有未登录）；其余情况返回 nil。
    func like() async -> String? {
        guard let targetRoom = room else { return nil }
        if guest || DYLiveAccountMode.isGuest { DYLiveModel.log("DDLIKE live state=skipped why=guest"); return nil }
        pendingLikes += 1
        scheduleLikeFlush(for: targetRoom)
        if (await DYNativeCookies.load()).map["sessionid"].map({ $0.isEmpty }) ?? true {
            guard loginHintShownFor != targetRoom else { return nil }
            loginHintShownFor = targetRoom
            return "点赞需要先登录"
        }
        return nil
    }

    /// 攒 0.35 秒内的点击合成一次请求；正在发的话，新的点击留到上一次结束后再发，不并发、不丢。
    private func scheduleLikeFlush(for targetRoom: String) {
        guard likeFlushTask == nil, !likeBusy else { return }
        likeFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            await self?.flushLikes(for: targetRoom)
        }
    }

    private func flushLikes(for targetRoom: String) async {
        likeFlushTask = nil
        guard room == targetRoom else { pendingLikes = 0; return }
        // 游客模式点赞一律丢弃：攒赞窗口内切了游客也不能漏出去（like() 入口拦截之外的兜底）
        if guest || DYLiveAccountMode.isGuest { pendingLikes = 0; DYLiveModel.log("DDLIKE live state=skipped why=guest-flush"); return }
        let count = min(pendingLikes, 15)   // 官网单次也有上限；超出的丢弃，不攒成大包触发风控
        pendingLikes = 0
        guard count > 0 else { return }
        likeBusy = true
        defer {
            likeBusy = false
            if pendingLikes > 0, room == targetRoom { scheduleLikeFlush(for: targetRoom) }
        }
        let token = generation
        guard DYNative.enabled, DYNative.liveWriteEnabled else {
            // 原生直连点赞会作废登录：改在后台官网直播间里双击播放器（官方点赞入口），等官方点赞请求的回包确认
            await likeViaWeb(count: count, targetRoom: targetRoom, token: token)
            return
        }
        // 房间号取不到就多等几轮（页面刚重载 / 刚进房时 SSR 还没写好），仍取不到就静默放弃，不弹窗
        var rid: String?
        for _ in 0..<6 {
            rid = await resolveNativeRoomID()
            if rid != nil || room != targetRoom { break }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        guard let rid, room == targetRoom, generation == token, !DYLiveAccountMode.isGuest else {
            DYLiveModel.log("DDLIKE live state=skipped why=no-room-id count=\(count)")
            return
        }
        let outcome = await DYNative.sendLiveLike(roomID: rid, webRID: targetRoom, count: count)
        switch outcome {
        case .liked: DYLiveModel.log("DDLIKE live state=liked count=\(count)")
        case .rejected(let code, let msg): DYLiveModel.log("DDLIKE live state=rejected code=\(code) count=\(count) message=\(msg ?? "-")")
        case .unknown(let why): DYLiveModel.log("DDLIKE live state=unknown count=\(count) why=\(why)")
        case .unavailable(let why): DYLiveModel.log("DDLIKE live state=unavailable count=\(count) why=\(why)")
        }
    }

    /// 官网直播间点赞：播放器上的 #LikeLayout 层就是官方双击点赞入口（连点 500ms 内每下记一个赞）。
    /// 不重发；结果看页面自己发出的 /webcast/room/like/ 回包。
    private func likeViaWeb(count: Int, targetRoom: String, token: UUID) async {
        let raw = try? await web.callAsyncJavaScript(Self.webLikeJS, arguments: ["count": count], contentWorld: .page)
        guard room == targetRoom, generation == token else { return }
        guard let s = raw as? String, let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            DYLiveModel.log("DDLIKE live via=web state=js-error count=\(count)"); return
        }
        DYLiveModel.log("DDLIKE live via=web state=\(o["state"] ?? "-") count=\(count) req=\(o["req"] ?? 0) codes=\(o["codes"] ?? "-")")
    }

    static let webLikeJS = #"""
    const layer = document.querySelector('#LikeLayout > div');
    if (!layer) return JSON.stringify({ state: 'no-layer' });
    const text = (document.body && document.body.innerText) || '';
    if (/登录后即可点赞|需先登录/.test(text)) return JSON.stringify({ state: 'login' });
    if (!window.__ddLikeHook) {
      window.__ddLikeHook = true; window.__ddLikeLog = [];
      const rec = (status, body) => { let code = -1; try { code = JSON.parse(body).status_code } catch (e) {} window.__ddLikeLog.push({ status, code }); };
      const open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, u) { this.__ddLike = /\/webcast\/room\/like\//.test(String(u)); return open.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function () {
        if (this.__ddLike) this.addEventListener('loadend', () => { let b = ''; try { b = this.responseType === '' || this.responseType === 'text' ? this.responseText : '' } catch (e) {} rec(this.status, b); });
        return send.apply(this, arguments);
      };
      const f = window.fetch;
      window.fetch = function (u, i) {
        const p = f.apply(this, arguments);
        if (/\/webcast\/room\/like\//.test(String(u && u.url || u))) p.then(r => r.clone().text().then(b => rec(r.status, b))).catch(() => rec(-1, ''));
        return p;
      };
    }
    const start = window.__ddLikeLog.length;
    const r = layer.getBoundingClientRect();
    const click = () => layer.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, button: 0,
      clientX: r.x + r.width * (0.35 + Math.random() * 0.3), clientY: r.y + r.height * (0.35 + Math.random() * 0.3) }));
    const sleep = ms => new Promise(z => setTimeout(z, ms));
    click();
    for (let i = 0; i < count; i++) { await sleep(110 + Math.floor(Math.random() * 60)); click(); }
    for (let i = 0; i < 30 && window.__ddLikeLog.length === start; i++) await sleep(100);
    await sleep(300);
    const got = window.__ddLikeLog.slice(start);
    if (/登录后即可点赞/.test((document.body && document.body.innerText) || '')) return JSON.stringify({ state: 'login', req: got.length });
    if (!got.length) return JSON.stringify({ state: 'unconfirmed', req: 0 });
    const ok = got.every(x => x.status === 200 && (x.code === 0 || x.code === -1));
    return JSON.stringify({ state: ok ? 'liked' : 'rejected', req: got.length, codes: got.map(x => x.status + ':' + x.code).join(',') });
    """#

    /// 输入框状态：可用 / 还在加载 / 需要登录 / 被限制。
    /// 未登录时官网不渲染输入框，只在聊天区显示「需先登录，才能开始聊天」，光看有没有输入框会误判成「连接中」。
    static let composerStateJS = #"""
    (() => {
      const box = document.querySelector('[data-e2e="live-chatting"] [contenteditable="true"], textarea, [contenteditable="true"]');
      if (box && !box.disabled && !box.readOnly && box.getAttribute('aria-disabled') !== 'true') return { ready: true };
      const text = (document.body && document.body.innerText) || '';
      if (/需先登录|请先登录|登录后(?:才能|即可)/.test(text)) return { ready: false, wall: 'login' };
      const limit = text.match(/(?:已被?禁言|评论(?:已)?关闭|无法发言|发言已关闭)[^\n]{0,12}/);
      if (limit) return { ready: false, wall: 'limited', note: limit[0] };
      return { ready: false };
    })()
    """#

    static let sendJS = #"""
    return await (async () => {
      const box = document.querySelector('[data-e2e="live-chatting"] [contenteditable="true"], textarea, [contenteditable="true"]');
      // 失败时把页面上的限制提示一起带回去：登录墙 / 禁言 / 需要验证，光看状态码分不清
      const hint = () => {
        const t = (document.body && document.body.innerText) || '';
        const m = t.match(/(?:需先登录|请先登录|登录后(?:才能|即可)发言|已被?禁言|评论(?:已)?关闭|完成验证|安全验证|验证码)[^\n]{0,10}/);
        return m ? m[0] : null;
      };
      const fail = (state, message) => JSON.stringify({ state, message, hint: hint() });
      if (!box) return fail('loading', '评论区连接中，请等待输入框加载完成');
      if (box.disabled || box.readOnly || box.getAttribute('aria-disabled') === 'true') return fail('disabled', '直播间暂不能发言，请查看官网限制提示');
      if (window.__ddLiveSending) return fail('busy', '上一条直播发言仍在确认中，请勿重复提交');
      window.__ddLiveSending = true;
      let resolveAck, finished = false;
      const ack = new Promise(resolve => { resolveAck = resolve; });
      const finish = result => { if (!finished) { finished = true; resolveAck(result); } };
      const isChat = url => { try { return new URL(url, location.href).pathname.replace(/\/$/, '') === '/webcast/room/chat'; } catch { return false; } };
      const capture = (url, http, body) => {
        if (!isChat(url)) return;
        let d; try { d = JSON.parse(body); } catch { return; }
        const data = d.data || {}, messageID = data.msg_id_str || data.msg_id || data.id;
        if (http === 200 && d.status_code === 0 && messageID) {
          finish({ state: 'sent', code: 0, messageID: String(messageID) });
        } else if (typeof d.status_code === 'number' && d.status_code !== 0) {
          finish({ state: 'rejected', code: d.status_code, message: data.prompts || data.message || d.status_msg || '直播平台拒绝了发言' });
        }
      };
      const oldSend = XMLHttpRequest.prototype.send, oldFetch = window.fetch;
      function observeSend(...args) {
        this.addEventListener('load', () => { try { capture(this.responseURL, this.status, this.responseText); } catch {} }, { once: true });
        return oldSend.apply(this, args);
      }
      async function observeFetch(...args) {
        const r = await oldFetch.apply(this, args);
        if (isChat(r.url)) { try { capture(r.url, r.status, await r.clone().text()); } catch {} }
        return r;
      }
      XMLHttpRequest.prototype.send = observeSend;
      window.fetch = observeFetch;
      const timer = setTimeout(() => finish({ state: 'unconfirmed', message: '未收到直播平台确认，请先查看聊天记录，勿连续重发' }), 10000);
      try {
        box.focus();
        if (box.tagName === 'TEXTAREA') {
          Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(box, text);
          box.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' }));
          box.dispatchEvent(new Event('change', { bubbles: true }));
        } else {
          // Slate/EditorKit 必须走原生编辑事务；修改 innerText 不会同步官网编辑器模型。
          const range = document.createRange(); range.selectNodeContents(box);
          const selection = getSelection(); selection.removeAllRanges(); selection.addRange(range);
          if (!document.execCommand('insertText', false, text)) return fail('compose-error', '官网编辑器未接受输入，内容已保留');
        }
        await new Promise(resolve => setTimeout(resolve, 300));
        const actual = (box.tagName === 'TEXTAREA' ? box.value : box.innerText) || '';
        // [表情] 代码官网编辑器可能换成图片节点（innerText 里就没有了）：比的时候两边都去掉表情代码
        const plain = s => s.replace(/\u200b/g, '').replace(/\[[^\[\]]{1,12}\]/g, '').replace(/\s+/g, '');
        if (plain(actual) !== plain(text)) return fail('compose-error', '官网输入内容未同步，已取消提交');
        const button = [...document.querySelectorAll('[class*="send"], button')].find(b => /发送/.test(b.innerText || '') || /send-btn|sendBtn|send_btn/i.test(String(b.className)));
        if (button && box.getAttribute('data-slate-editor') !== 'true') {
          if (button.disabled || button.getAttribute('aria-disabled') === 'true') return fail('disabled', '直播间暂不能发言，请查看官网限制提示');
          button.click();
        } else {
          // 已在真实官网验证：该编辑器无发送按钮，Enter 会走官网签名与业务请求。
          for (const type of ['keydown', 'keypress', 'keyup']) box.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, charCode: 13, bubbles: true, cancelable: true, composed: true }));
        }
        return JSON.stringify(await ack);
      } finally {
        clearTimeout(timer);
        if (XMLHttpRequest.prototype.send === observeSend) XMLHttpRequest.prototype.send = oldSend;
        if (window.fetch === observeFetch) window.fetch = oldFetch;
        window.__ddLiveSending = false;
      }
    })();
    """#

    // MARK: 原始弹幕数据

    static let imHandler = "ddLiveIM"

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.name == Self.imHandler, let body = message.body as? [String: Any],
              let kind = body["k"] as? String else { return }
        if kind == "open" {
            DYLiveModel.log("DDLIVEIM ws-open after=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - openedAt))s")
            return
        }
        guard let b64 = body["b"] as? String, let raw = Data(base64Encoded: b64), room != nil else { return }
        let token = generation
        // 解 gzip / protobuf 放后台，别占主线程（热门直播间一秒几十条）
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (events, methods, stats) = DYLiveIM.events(fromFrame: raw, kind: kind)
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                if !stats.isEmpty { var s = self.stats; s.apply(stats); if s != self.stats { self.stats = s } }
                self.receive(events: events, methods: methods, kind: kind, bytes: raw.count, raw: raw)
            }
        }
    }

    private func receive(events: [DYLiveIMEvent], methods: [String], kind: String, bytes: Int, raw: Data) {
        for method in methods { imMethodCounts[method, default: 0] += 1 }
        for event in events { imEventCounts[event.kind.rawValue, default: 0] += 1 }
        if !methods.isEmpty, imFirstAt == nil {
            imFirstAt = ProcessInfo.processInfo.systemUptime
            DYLiveModel.log("DDLIVEIM first kind=\(kind) after=\(String(format: "%.2f", imFirstAt! - openedAt))s room=\(room ?? "-") guest=\(guest ? 1 : 0) n=\(methods.count) events=\(events.count)")
        }
        #if DEBUG
        logShapes(raw: raw, kind: kind)
        #endif
        guard !events.isEmpty else { return }
        for event in events {
            for badge in event.badges { DYLiveBadgeImages.shared.prepareIfNeeded(badge) }
        }
        if !imActive {
            imActive = true
            DYLiveModel.log("DDLIVEIM active room=\(room ?? "-") guest=\(guest ? 1 : 0) (页面文字停用)")
        }
        let (list, passing) = DYLiveIM.split(events)
        if !list.isEmpty { messages = DYLiveIM.merge(messages, list) }
        if let passing { ticker = passing }
    }

    private func logIMSummary() {
        guard let room, !imMethodCounts.isEmpty else { return }
        let giftFrames = imMethodCounts["WebcastGiftMessage"] ?? 0
        let methods = imMethodCounts.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ",")
        DYLiveModel.log("DDLIVEIM summary room=\(room) guest=\(guest ? 1 : 0) events=\(imEventCounts.values.reduce(0, +)) giftFrames=\(giftFrames) giftEvents=\(imEventCounts["gift"] ?? 0) methods=\(methods)")
    }

    #if DEBUG
    /// 每种消息记前两条的字段结构（只有字段号和长度，不含内容），用来核对字段号
    private func logShapes(raw: Data, kind: String) {
        var body = raw
        if kind == "ws" { guard let f = DYLivePB.decode(raw), let p = f.data(8) else { return }; body = p }
        if DYGzip.isGzip(body) { body = DYGzip.inflate(body) ?? Data() }
        guard let r = DYLivePB.decode(body) else { return }
        for m in r.subs(1) {
            let method = m.string(1)
            let n = imShapeLogged[method, default: 0]
            imShapeLogged[method] = n + 1
            guard n < 2, let payload = m.data(2) else { continue }
            DYLiveModel.log("DDLIVEIM shape \(method) \(DYLivePB.shape(payload).prefix(500))")
        }
    }
    #endif

    /// 截网页收到的原始弹幕数据：WebSocket（webcast/im/push）帧、im/fetch 回包，原样 base64 交给 Swift。
    /// 包一层的函数 toString 仍返回原生的，页面检测到被改的概率小一些；出任何错都不影响页面本身。
    static let imHookJS = #"""
    (() => {
      if (window.__ddImHook) return; window.__ddImHook = 1;
      const H = () => window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ddLiveIM;
      const b64 = u => { let s = ''; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode.apply(null, u.subarray(i, i + 0x8000)); return btoa(s); };
      const post = (k, buf) => { try { const h = H(); if (h && buf && buf.byteLength) h.postMessage({ k, b: b64(new Uint8Array(buf)) }); } catch (e) {} };
      const isIM = u => /webcast\/im\/(push|fetch)/.test(String(u || ''));
      const native = (fn, orig) => { try { Object.defineProperty(fn, 'toString', { value: () => Function.prototype.toString.call(orig) }); } catch (e) {} return fn; };
      try {
        const WS = window.WebSocket;
        const Hooked = native(function (url, protocols) {
          const ws = protocols === undefined ? new WS(url) : new WS(url, protocols);
          if (isIM(url)) {
            try { const h = H(); if (h) h.postMessage({ k: 'open' }); } catch (e) {}
            ws.addEventListener('message', ev => {
              const d = ev.data;
              if (d instanceof ArrayBuffer) post('ws', d);
              else if (d && typeof d.arrayBuffer === 'function') d.arrayBuffer().then(b => post('ws', b)).catch(() => {});
            });
          }
          return ws;
        }, WS);
        Hooked.prototype = WS.prototype;
        for (const k of ['CONNECTING', 'OPEN', 'CLOSING', 'CLOSED']) Hooked[k] = WS[k];
        window.WebSocket = Hooked;
      } catch (e) {}
      try {
        const f = window.fetch;
        window.fetch = native(function (input) {
          const p = f.apply(this, arguments);
          try {
            const u = input && input.url ? input.url : input;
            if (/webcast\/im\/fetch/.test(String(u))) p.then(r => r.clone().arrayBuffer()).then(b => post('fetch', b)).catch(() => {});
          } catch (e) {}
          return p;
        }, f);
      } catch (e) {}
      try {
        const P = XMLHttpRequest.prototype, open = P.open, send = P.send;
        P.open = native(function (m, u) { this.__ddIm = /webcast\/im\/fetch/.test(String(u)); return open.apply(this, arguments); }, open);
        P.send = native(function () {
          if (this.__ddIm) this.addEventListener('load', () => { try { if (this.response instanceof ArrayBuffer) post('fetch', this.response); } catch (e) {} });
          return send.apply(this, arguments);
        }, send);
      } catch (e) {}
    })();
    """#

    /// 从网页里取数字 room_id：URL 末尾的 web_rid 不能直接当 room_id 用
    static let roomIDJS = #"""
    (() => {
      const dig = (o, p) => p.split('.').reduce((a, k) => (a && a[k] != null) ? a[k] : undefined, o);
      const state = window.__INITIAL_SSR_STATE__;
      for (const path of ['roomStore.roomInfo.room', 'roomInfo.room', 'room']) {
        const r = state ? dig(state, path) : null;
        if (r && (r.id_str || r.id)) return String(r.id_str || r.id);
      }
      const html = document.documentElement.innerHTML;
      const m = html.match(/"room_id_str"\s*:\s*"(\d{6,})"/) || html.match(/"room_id"\s*:\s*"?(\d{6,})/);
      return m ? m[1] : '';
    })()
    """#

    private func resolveNativeRoomID() async -> String? {
        guard let webRid = room else { return nil }
        if nativeRoomFor == webRid, let id = nativeRoomID, !id.isEmpty { return id }
        // 原生开关：从匿名进房接口拿数字 room_id（不带登录、约 0.4 秒），不用等直播网页加载
        if DYNativeSwitch.liveRoomID.on {
            let t0 = Date()
            if let s = await DYLiveEnterClient.streams(webRid: webRid), !s.id.isEmpty {
                guard room == webRid else { return nil }
                nativeRoomID = s.id
                nativeRoomFor = webRid
                DYLiveModel.log("DDLIVECHAT room-id via=native ms=\(Int(Date().timeIntervalSince(t0) * 1000))")
                return s.id
            }
            DYLiveModel.log("DDLIVECHAT room-id native miss fallback=page")
        }
        // 页面刚打开时 SSR 状态可能还没写好：能原生直发就多等几轮，别让用户为了一个 id 去等输入框
        let attempts = canSendNatively ? 10 : 1
        for attempt in 0..<attempts {
            if let raw = try? await web.evaluateJavaScript(Self.roomIDJS),
               let id = raw as? String, !id.isEmpty {
                guard room == webRid else { return nil }
                nativeRoomID = id
                nativeRoomFor = webRid
                return id
            }
            if attempt + 1 < attempts { try? await Task.sleep(nanoseconds: 400_000_000) }
            if Task.isCancelled { return nil }
        }
        return nil
    }

    /// 重新加载官网页面（登录态变了 / 页面显示登录墙时用），房间不变
    func refresh() {
        guard room != nil else { return }
        composer = .loading
        composerLogged = false
        web.reload()
    }

    func close() {
        timer?.invalidate(); timer = nil
        generation = UUID()
        room = nil
        canSendNatively = false
        composer = .loading
        nativeRoomID = nil
        nativeRoomFor = nil
        messages = []
        ticker = nil
        stats = DYLiveRoomStats()
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let s = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(s) ? .allow : .cancel)
    }

    private func poll() {
        ticks += 1
        if ticks.isMultiple(of: 30) { logIMSummary() }
        let token = generation
        let script = "({items: \(Self.pollJS), state: \(Self.composerStateJS)})"
        web.evaluateJavaScript(script) { [weak self] r, _ in
            guard let self, self.generation == token, let payload = r as? [String: Any],
                  let arr = payload["items"] as? [[String]] else { return }
            let state = payload["state"] as? [String: Any] ?? [:]
            let ready = state["ready"] as? Bool ?? false
            let current: Composer
            if ready {
                current = .ready
            } else if state["wall"] as? String == "login" {
                current = .loginRequired
            } else if let note = state["note"] as? String {
                current = .unavailable(note)
            } else {
                current = .loading
            }
            if self.composer != current {
                DYLiveModel.log("DDCHAT composer=\(current) ready=\(ready) wall=\(state["wall"] ?? "-")")
            }
            if ready, !self.composerLogged {
                self.composerLogged = true
                #if DEBUG
                if ProcessInfo.processInfo.environment["DOUDUO_COMPOSERDIAG"] == "1" {
                    self.web.evaluateJavaScript(Self.composerDiagJS) { d, _ in DYLiveModel.log("DDCHAT composer-diag \(String(describing: d ?? "nil").prefix(3500))") }
                }
                #endif
                DYLiveModel.log("DDCHAT_COMPOSER_READY elapsed=\(String(format: "%.3f", ProcessInfo.processInfo.systemUptime - self.openedAt))")
            }
            self.composer = current
            if self.ticks % 10 == 1 {
                DYLiveModel.log("DDCHAT tick=\(self.ticks) new=\(arr.count)")
                #if DEBUG
                if arr.isEmpty || ProcessInfo.processInfo.environment["DOUDUO_CHATPROBE"] == "1" {
                    self.web.evaluateJavaScript(Self.diagJS) { d, _ in DYLiveModel.log("DDCHAT diag \(String(describing: d ?? "nil").prefix(3200))") }
                }
                #endif
            }
            // 已经在用原始弹幕数据：页面文字只是同一批消息的渲染结果，不再重复加
            guard !arr.isEmpty, !self.imActive else { return }
            var m: [DYLiveIMEvent] = []
            for p in arr where p.count == 2 {
                self.seq += 1
                m.append(DYLiveIMEvent(id: "dom:\(self.seq)", kind: .chat, user: p[0], text: p[1]))
            }
            self.messages = DYLiveIM.merge(self.messages, m)
        }
    }

    private static let noMediaJS = """
    (() => {
      const P = HTMLMediaElement.prototype;
      P.play = function () { try { this.muted = true; this.pause(); } catch (e) {} return Promise.resolve(); };
      const kill = () => document.querySelectorAll('video,audio').forEach(v => { try { v.muted = true; v.pause(); v.removeAttribute('src'); v.load(); } catch (e) {} });
      document.addEventListener('DOMContentLoaded', kill);
      new MutationObserver(kill).observe(document.documentElement, { childList: true, subtree: true });
    })();
    """

    #if DEBUG
    /// 只读：输入框所在区域里有哪些按钮 / 面板（表情、快捷评论、@ 等），用来对齐网页能发什么
    private static let composerDiagJS = #"""
    (() => {
      const box = document.querySelector('[data-e2e="live-chatting"] [contenteditable="true"], [contenteditable="true"]');
      if (!box) return 'no-box';
      let root = box; for (let i = 0; i < 6 && root.parentElement; i++) root = root.parentElement;
      const out = [];
      for (const e of root.querySelectorAll('*')) {
        const cls = String(e.className && e.className.baseVal !== undefined ? e.className.baseVal : e.className || '').slice(0, 50);
        const aria = e.getAttribute('aria-label') || e.getAttribute('title') || e.getAttribute('data-e2e') || '';
        const own = [...e.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent.trim()).join('').slice(0, 16);
        const clickable = e.tagName === 'BUTTON' || e.getAttribute('role') === 'button' || getComputedStyle(e).cursor === 'pointer';
        if (clickable || aria || own) out.push(e.tagName + '.' + cls + (aria ? '[' + aria + ']' : '') + (own ? '"' + own + '"' : '') + (e.querySelector('svg,img') ? '+icon' : ''));
      }
      const e2e = [...document.querySelectorAll('[data-e2e]')].map(e => e.getAttribute('data-e2e')).filter(x => /chat|emoji|gift|comment|input|send|quick|at/i.test(x));
      const imgs = [...root.querySelectorAll('img')];
      const attrs = imgs.slice(0, 4).concat(imgs.slice(-3)).map(i => ({ cls: String(i.className).slice(0, 30), alt: i.alt, title: i.title, dn: i.dataset ? JSON.stringify(i.dataset).slice(0, 60) : '', parent: String(i.parentElement && i.parentElement.className).slice(0, 30), ptitle: i.parentElement && (i.parentElement.title || i.parentElement.getAttribute('aria-label')) }));
      const sections = [...root.querySelectorAll('h3, .tabs-nav-list-item')].map(h => h.innerText.trim());
      return 'imgs=' + imgs.length + ' sections=' + JSON.stringify(sections) + ' attrs=' + JSON.stringify(attrs) + ' items=' + JSON.stringify(out.slice(0, 12)) + ' e2e=' + JSON.stringify([...new Set(e2e)].slice(0, 40));
    })()
    """#
    #endif

    private static let diagJS = #"""
    (() => {
      const cls = {};
      document.querySelectorAll('[class]').forEach(e => String(e.className).split(/\s+/).forEach(c => { if (/chat|comment|msg|message|barrage|danmu/i.test(c)) cls[c] = (cls[c] || 0) + 1; }));
      const txt = (document.body && document.body.innerText || '').replace(/\s+/g, ' ').slice(0, 300);
      const inputs = [...document.querySelectorAll('textarea,input,[contenteditable],[role="textbox"]')].map(e => ({tag:e.tagName,ce:e.getAttribute('contenteditable'),role:e.getAttribute('role'),cls:String(e.className).slice(0,100),disabled:!!e.disabled,editable:e.isContentEditable}));
      const buttons = [...document.querySelectorAll('[class*="send"],button')].filter(b => /发送/.test(b.innerText || '') || /send-btn|sendBtn|send_btn/i.test(String(b.className))).map(b => ({tag:b.tagName,cls:String(b.className),disabled:!!b.disabled,aria:b.getAttribute('aria-disabled')}));
      return 'url=' + location.origin + location.pathname + ' title=' + document.title + ' inputs=' + JSON.stringify(inputs).slice(0,650) + ' buttons=' + JSON.stringify(buttons).slice(0,450) + ' cls=' + JSON.stringify(cls).slice(0,100) + ' txt=' + txt.slice(0,80);
    })()
    """#

    /// 找聊天条目：优先 webcast-chatroom___item；类名混淆时退回「聊天区里的叶子行」。读过的打标记不重复
    private static let pollJS = #"""
    (() => {
      const items = [...document.querySelectorAll('[class*="chatroom___item"]')].filter(e => !e.parentElement.closest('[class*="chatroom___item"]'));
      const out = [];
      for (const it of items) {
        if (it.dataset.dd) continue;
        it.dataset.dd = '1';
        const t = (it.innerText || '').replace(/\s+/g, ' ').trim();
        if (!t || t.length > 120) continue;
        // 进场 / 点赞 / 关注这类系统消息：「xxx 来了」整句保留
        const i = t.search(/[：:]/);
        if (i > 0 && i < 24) out.push([t.slice(0, i).replace(/^.*?(\S+)$/, '$1').trim(), t.slice(i + 1).trim()]);
        else out.push(['', t]);
      }
      return out.slice(-30);
    })()
    """#
}

/// 挂进窗口，JS 定时器 / WebSocket 才不被系统节流
struct DYLiveChatHost: UIViewRepresentable {
    /// 不能用 @ObservedObject：DYLiveChat 每来一条弹幕都会 publish，
    /// 那样 updateUIView 会被高频调用，把 WebView 从视图树里摘下再挂回，
    /// WebSocket 跟着反复断线重连，评论就永远加载不出来。
    /// 只需要在切换游客模式（换了 web 实例）时重挂，所以用普通 let + 局部判断。
    let chat: DYLiveChat
    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        v.clipsToBounds = true
        v.isUserInteractionEnabled = false
        v.accessibilityElementsHidden = true
        attach(chat.web, to: v)
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        // 只有 web 实例真的换了才重挂一次
        guard uiView.subviews.first !== chat.web else { return }
        attach(chat.web, to: uiView)
    }
    private func attach(_ web: WKWebView, to host: UIView) {
        host.subviews.forEach { $0.removeFromSuperview() }
        web.alpha = 0.01
        host.addSubview(web)
    }
}

/// 普通评论开头的徽章，画成可以嵌进文字里的图片。
/// 徽章要和昵称、正文排在同一段文字里，评论换到第二行时才能从最左边开始；
/// 文字里只能放现成的图片，不能放 CachedAsyncImage 这种会自己加载的界面，所以在这里先备好：
/// 拉图 → 画成一张（高 displayHeight；星守护把团名写在徽章自带的胶囊上）→ 裁掉四周透明边 → 右侧留出间距。
/// 礼物评论也用这里画好的图，所以两种评论里的徽章长得一样。
/// 还没备好的徽章先不显示，备好后通知界面重画。
@MainActor
final class DYLiveBadgeImages: ObservableObject {
    static let shared = DYLiveBadgeImages()
    /// 只用来通知界面「有新徽章备好了」
    @Published private(set) var version = 0
    /// 徽章右侧留多少空：none 给礼物评论（间距由 HStack 管），gap 给徽章之间，beforeName 给最后一个徽章和昵称之间
    enum Trailing: CaseIterable { case none, gap, beforeName }
    private struct Key: Hashable { let badge: DYLiveBadge; let trailing: Trailing }
    private var images: [Key: UIImage] = [:]
    private var imageOrder: [Key] = []
    private enum Preparation { case downloading, rendering }
    private var pending: [DYLiveBadge: Preparation] = [:]
    // 短时压住坏地址的重复请求。原图被其他入口补齐时不必等到冷却结束。
    private var retryAfter = DYLiveIM.DYBoundedCache<DYLiveBadge, Date>(capacity: 200)

    func image(for b: DYLiveBadge, trailing: Trailing) -> UIImage? {
        if let img = images[Key(badge: b, trailing: trailing)] { return img }
        prepareIfNeeded(b)
        return nil
    }

    func prepareIfNeeded(_ b: DYLiveBadge) {
        guard images[Key(badge: b, trailing: .none)] == nil,
              pending[b] != .rendering, let url = URL(string: b.url) else { return }
        // 别处已补齐原图时，直接进入渲染，不能被先前还在等网络的任务挡住。
        if let art = ImageCache.shared.memoryCached(url) {
            pending[b] = .rendering
            Task { render(b, art: art) }
            return
        }
        guard pending[b] == nil else { return }
        if let until = retryAfter.value(for: b), until > Date() { return }
        pending[b] = .downloading
        Task {
            let downloaded = await ImageCache.shared.load(url)
            guard pending[b] == .downloading else { return }
            guard let art = downloaded ?? ImageCache.shared.memoryCached(url) else {
                pending[b] = nil
                retryAfter.insert(Date().addingTimeInterval(10), for: b)
                return
            }
            render(b, art: art)
        }
    }

    private func render(_ b: DYLiveBadge, art: UIImage) {
        defer { pending[b] = nil }
        guard let drawn = draw(b, art: art) else { return }
        for t in Trailing.allCases {
            // 与原来 HStack 的间距一致：徽章之间 3pt，最后一个徽章和昵称之间 4pt
            let pad: CGFloat = switch t { case .none: 0; case .gap: 3; case .beforeName: 4 }
            let key = Key(badge: b, trailing: t)
            if images[key] != nil { imageOrder.removeAll { $0 == key } }
            imageOrder.append(key)
            images[key] = pad == 0 ? drawn : Self.padded(drawn, trailing: pad)
        }
        while images.count > 600, !imageOrder.isEmpty {
            let oldest = imageOrder.removeFirst()
            images.removeValue(forKey: oldest)
        }
        version += 1
    }

    private func draw(_ b: DYLiveBadge, art: UIImage) -> UIImage? {
        let h = b.displayHeight
        let view = Group {
            if b.isStarGuard, !b.clubName.isEmpty {
                Self.starGuard(art: DYEmojiStore.scaled(art, toFit: CGSize(width: CGFloat.infinity, height: h)),
                               name: b.clubName, height: h)
            } else {
                Image(uiImage: art).resizable().scaledToFit().frame(height: h)
            }
        }
        let renderer = ImageRenderer(content: view)
        renderer.scale = UIScreen.main.scale
        guard let full = renderer.uiImage else { return nil }
        let cut = DYEmojiStore.trimmed(full)
        guard cut.size.height > DYInlineImage.maxHeight else { return cut }
        return DYEmojiStore.scaled(cut, toFit: CGSize(width: CGFloat.infinity, height: DYInlineImage.maxHeight))
    }

    /// 星守护：照官方做法，只用徽章图自己的金色胶囊当底，把胶囊右边的空段拉长，团名写在上面。
    /// 徽章图（star_guard_advanced_badge_N，90x48）左边是蓝心和箭头，右边是空的金色胶囊。
    /// 左边连心带箭头保留原样（1.31 倍高），右端圆头保留半个高，只拉长中间：团名多长胶囊就多长。
    /// 比例按官方截图量的：团名从胶囊左端 1.5 倍胶囊高处开始、字高约 0.6 倍胶囊高、右边留 0.47 倍。
    /// 团名最多 3 个汉字（英文也差不多宽），胶囊不会长到挤占昵称。
    private static func starGuard(art: UIImage, name: String, height h: CGFloat) -> some View {
        let trail = min(h / 2, art.size.width / 3)
        let lead = max(0, min(h * 1.31, art.size.width - trail - 1))
        return Text(name)
            .font(.system(size: h * 0.55, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, lead)
            .padding(.trailing, h * 0.41)
            .frame(height: h)
            .background(
                Image(uiImage: art)
                    .resizable(capInsets: EdgeInsets(top: 0, leading: lead, bottom: 0, trailing: trail),
                               resizingMode: .stretch)
            )
    }

    private static func padded(_ img: UIImage, trailing: CGFloat) -> UIImage {
        let size = CGSize(width: img.size.width + trailing, height: img.size.height)
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = img.scale
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: img.size))
        }
    }
}

struct DYLiveChatScrollGeometry: Equatable {
    var contentHeight: CGFloat
    var offsetY: CGFloat
    var containerHeight: CGFloat
    var bottomInset: CGFloat

    var overflows: Bool { contentHeight > containerHeight - bottomInset }
}

/// 弹幕底部跟随的记忆。放在引用对象里：滚动回调每一帧都会来，
/// 不能把上一帧高度 / offset 写进 @State，否则滚动中反复触发 SwiftUI 重算。
/// 关键是不用「离底 16pt 以内」这种猜测：用户拖动或惯性向上才退出跟随；
/// 静止帧、内容变高、程序滚动都不许反改用户意图，只有真正回到 0pt 底边才恢复。
final class DYLiveChatFollowMemory {
    enum ScrollPhase {
        case idle
        case tracking
        case interacting
        case decelerating
        case animating
    }

    private var wantsBottom = true
    private var lastOffsetY: CGFloat?
    private var lastBottomDistance: CGFloat = 0
    private var lastOffsetDelta: CGFloat = 0
    private var phaseUserDriven = false
    private var touchMovesTowardHistory = false

    var userDriven: Bool { phaseUserDriven || touchMovesTowardHistory }

    func followBottom() {
        wantsBottom = true
    }

    func transitionDescription(wants: Bool, userDriven: Bool) -> String {
        "wants=\(wants ? 1 : 0) bottom=\(String(format: "%.2f", lastBottomDistance)) delta=\(String(format: "%.2f", lastOffsetDelta)) user=\(userDriven ? 1 : 0) touch=\(touchMovesTowardHistory ? 1 : 0) phase=\(phaseUserDriven ? 1 : 0)"
    }

    func note(newPhase: ScrollPhase) {
        switch newPhase {
        case .interacting, .decelerating:
            phaseUserDriven = true
        case .idle, .animating, .tracking:
            phaseUserDriven = false
        }
    }

    /// 手指向下拖动会让内容向历史消息方向移动。这个信号只用于抢在几何回调前
    /// 识别明确触摸方向；是否离开跟随最终仍由真实 offset 变化决定。
    func noteTouch(active: Bool, translationY: CGFloat) {
        guard active else {
            touchMovesTowardHistory = false
            return
        }
        if translationY > 1 { touchMovesTowardHistory = true }
    }

    func update(geometry: DYLiveChatScrollGeometry, userDriven: Bool) -> Bool {
        let visibleBottom = max(0, geometry.containerHeight - geometry.bottomInset)
        let bottomDistance = max(0, geometry.contentHeight - geometry.offsetY - visibleBottom)
        let offsetDelta = lastOffsetY.map { geometry.offsetY - $0 } ?? 0
        lastOffsetY = geometry.offsetY
        lastBottomDistance = bottomDistance
        lastOffsetDelta = offsetDelta

        if bottomDistance == 0 {
            wantsBottom = true
        } else if userDriven, offsetDelta < 0 {
            wantsBottom = false
        }
        return wantsBottom
    }
}

/// 抖音直播同款：左下角滚动聊天列表，最新的在最下面。
/// 弹幕里的 [表情] 换成官方表情图；礼物带礼物图和个数；大表情显示图片；进场 / 点赞 / 关注用淡一点的样式。
struct DYLiveChatOverlay: View {
    let messages: [DYLiveIMEvent]
    var ticker: DYLiveIMEvent? = nil
    /// 露出几行（官方横屏 5 行、竖屏多几行）；超出的往上被裁掉，上沿虚化淡出
    var rows: Int = 6
    var onChatTouch: (Bool) -> Void = { _ in }
    /// 一行大约多高（15pt 字 + 上下内边距 + 行距），按官方截图量的；
    /// 气泡内边距从 4 收到 3、行距从 5 收到 3 后同步下调，否则固定高度会裁掉最后一行。
    static let rowHeight: CGFloat = 27
    @State private var userWantsBottom = true
    @State private var canScroll = false
    @State private var followMemory = DYLiveChatFollowMemory()
    @ObservedObject private var emoji = DYEmojiStore.shared
    @ObservedObject private var badgeImages = DYLiveBadgeImages.shared
    static let nameColor = Color(red: 0.6, green: 0.85, blue: 1.0)
    private static let giftColor = Color(red: 1.0, green: 0.82, blue: 0.45)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(messages) { m in
                        row(m)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.black.opacity(m.kind == .member || m.kind == .like ? 0.22 : 0.32), in: DYLiveBubbleShape())
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .accessibilityIdentifier("live.chat.\(m.kind.rawValue)")
                    }
                    if let t = ticker {
                        row(t)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(.black.opacity(0.18), in: DYLiveBubbleShape())
                            .id(t.id)
                            .transition(.opacity)
                            .accessibilityIdentifier("live.chat.ticker")
                    }
                    Color.clear.frame(width: 1, height: 1).id("bottom")
                }
            }
            // 只让系统负责首次进房和短内容贴底；尺寸变化必须由 userWantsBottom 决定，
            // 否则新消息 / ticker 一插入，系统会绕过状态机自己把列表拉回底部。
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollPhaseChange { _, newPhase in
                let phase: DYLiveChatFollowMemory.ScrollPhase = switch newPhase {
                case .idle: .idle
                case .tracking: .tracking
                case .interacting: .interacting
                case .decelerating: .decelerating
                case .animating: .animating
                @unknown default: .idle
                }
                followMemory.note(newPhase: phase)
            }
            .onScrollGeometryChange(for: DYLiveChatScrollGeometry.self) { geo in
                DYLiveChatScrollGeometry(contentHeight: geo.contentSize.height,
                                         offsetY: geo.contentOffset.y,
                                         containerHeight: geo.containerSize.height,
                                         bottomInset: geo.contentInsets.bottom)
            } action: { _, geometry in
                if canScroll != geometry.overflows {
                    canScroll = geometry.overflows
                    if !canScroll { onChatTouch(false) }
                }
                let wants = followMemory.update(geometry: geometry, userDriven: followMemory.userDriven)
                if userWantsBottom != wants {
                    userWantsBottom = wants
                    #if DEBUG
                    DYLiveModel.log("DDFOLLOW \(followMemory.transitionDescription(wants: wants, userDriven: followMemory.userDriven))")
                    #endif
                }
            }
            .onChange(of: messages.last?.id) { _, _ in
                guard userWantsBottom else { return }
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: ticker?.id) { _, _ in
                guard userWantsBottom else { return }
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    followMemory.noteTouch(active: true, translationY: value.translation.height)
                    onChatTouch(true)
                }
                .onEnded { value in
                    followMemory.noteTouch(active: false, translationY: value.translation.height)
                    onChatTouch(false)
                })
            .overlay(alignment: .bottomTrailing) {
                if !userWantsBottom {
                    Button {
                        followMemory.followBottom()
                        userWantsBottom = true
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    } label: {
                        Text("↓ 新消息")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(.black.opacity(0.55)))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 8)
                    .accessibilityIdentifier("live.chat.newMessages")
                }
            }
        }
        .frame(maxWidth: 320, alignment: .leading)
        // 固定高度、底对齐：多出来的往上被裁掉，上沿 30% 渐隐（官方同款「虚化隐藏」）
        .frame(height: CGFloat(rows) * Self.rowHeight, alignment: .bottom)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3),
                                     .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(canScroll)
        .onDisappear { onChatTouch(false) }
        .accessibilityIdentifier("live.chat")
    }

    private func name(_ m: DYLiveIMEvent) -> Text {
        m.user.isEmpty ? Text("") : Text(m.user + (m.kind == .chat || m.kind == .emoji ? "：" : " ")).foregroundStyle(Self.nameColor)
    }

    /// 礼物评论里的徽章。和普通评论共用 `DYLiveBadgeImages` 的离屏预渲染结果：
    /// 原始官方图先按显示高度画好、裁掉透明边，再嵌入界面；不按服务端宽高字段推算。
    /// 不给外层固定高度：图片加载后宽度会变，固定高度的行不会重新排版，
    /// 徽章会把后面的昵称和文字挤出气泡，看起来像评论没显示。
    @ViewBuilder private func badges(_ m: DYLiveIMEvent) -> some View {
        if !m.badges.isEmpty {
            HStack(spacing: 3) {
                ForEach(m.badges, id: \.self) { b in
                    if let img = badgeImages.image(for: b, trailing: .none) {
                        Image(uiImage: img)
                    }
                }
            }
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    /// 普通评论用：徽章当成句子开头的「字」，和昵称、正文排在同一段里，
    /// 换到第二行时从最左边开始；上下位置和表情一样对准汉字中线。
    private func badgeText(_ m: DYLiveIMEvent, pointSize: CGFloat = 15) -> Text {
        var out = Text("")
        for (i, b) in m.badges.enumerated() {
            if let img = badgeImages.image(for: b, trailing: i == m.badges.count - 1 ? .beforeName : .gap) {
                out = out + DYInlineImage.text(img, pointSize: pointSize)
            }
        }
        return out
    }

    @ViewBuilder private func row(_ m: DYLiveIMEvent) -> some View {
        switch m.kind {
        case .gift:
            HStack(spacing: 4) {
                badges(m)
                (name(m) + Text(m.text).foregroundStyle(Self.giftColor))
                    .font(.system(size: 15)).lineLimit(1)
                if let s = m.image, let url = URL(string: s) {
                    CachedAsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                        .frame(width: 24, height: 24)
                }
                if m.count > 1 {
                    Text("×\(m.count)").font(.system(size: 15, weight: .heavy).italic()).foregroundStyle(Self.giftColor)
                        .contentTransition(.numericText())
                }
            }
        case .emoji:
            HStack(spacing: 4) {
                name(m).font(.system(size: 15))
                if let s = m.image, let url = URL(string: s) {
                    CachedAsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                        .frame(width: 40, height: 40)
                } else {
                    emoji.rich(m.text).foregroundStyle(.white).font(.system(size: 15))
                }
            }
        case .member:
            (badgeText(m, pointSize: 14) + name(m) + Text(m.text).foregroundStyle(.white.opacity(0.75)))
                .font(.system(size: 14))
        case .like, .social, .ended:
            (name(m) + Text(m.text).foregroundStyle(.white.opacity(0.75)))
                .font(.system(size: 14))
        case .chat:
            (badgeText(m) + name(m) + emoji.rich(m.text).foregroundStyle(.white))
                .font(.system(size: 15))
        }
    }
}

private struct DYLiveBubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(max(rect.height / 2, 10), 16)).path(in: rect)
    }
}

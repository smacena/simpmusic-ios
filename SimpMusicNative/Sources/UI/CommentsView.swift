import SwiftUI

// MARK: State (CommentsViewModel.kt)

enum CommentsStatus { case loading, loaded, turnedOff, error }

struct CommentReplies {
    var open = false
    var items: [CommentItem] = []
    var nextToken: String?
    /// "Show more replies", in the request's language.
    var nextLabel: String?
    var loading = false
}

/// The comments sheet of Now Playing: YouTube Music's Comments tab for the track playing, its pages
/// and replies, and the signed-in writes (post, reply, like, dislike).
@MainActor
final class CommentsStore: ObservableObject {
    static let shared = CommentsStore()

    @Published private(set) var videoId: String?
    /// Whether the page was loaded signed in: a signed-out page carries no comment box and no action tokens.
    private(set) var signedIn: Bool?
    @Published private(set) var status: CommentsStatus = .loading
    @Published private(set) var header: CommentsHeader?
    @Published private(set) var comments: [CommentItem] = []
    @Published private(set) var nextToken: String?
    @Published private(set) var loadingMore = false
    /// Loading the next page failed: it waits for a tap instead of retrying on every scroll.
    @Published private(set) var moreFailed = false
    /// By comment id.
    @Published private(set) var replies: [String: CommentReplies] = [:]
    @Published private(set) var replyingTo: CommentItem?
    /// The top-level comment whose thread the reply joins; a reply to a reply joins its parent's thread.
    private var replyThreadId: String?
    @Published private(set) var posting = false
    /// A short message, as the Kotlin version's toast.
    @Published var toast: String?

    /// Bumped by every new track, so a page that arrives late cannot land in the wrong list.
    private var generation = 0
    private var pageTask: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    private var reacting: Set<String> = []
    private var localIds = 0

    /// Shows `videoId`'s comments. The ones already loaded for it stay, unless they were loaded with
    /// the other sign-in state: logging in from the sheet must bring the comment box back.
    func open(_ videoId: String) {
        let signed = Account.shared.isSignedIn
        if self.videoId == videoId, signedIn == signed, status != .error { return }
        load(videoId, signed)
    }

    func retry() {
        if let videoId { load(videoId, signedIn == true) }
    }

    private func load(_ id: String, _ signed: Bool) {
        pageTask?.cancel(); moreTask?.cancel()
        generation += 1
        let gen = generation
        videoId = id; signedIn = signed; status = .loading; header = nil; comments = []; nextToken = nil
        loadingMore = false; moreFailed = false; replies = [:]; replyingTo = nil; replyThreadId = nil; posting = false
        pageTask = Task {
            do {
                let page = try await InnerTube.shared.comments(videoId: id)
                guard gen == generation else { return }
                if let page {
                    header = page.header
                    // YouTube sometimes repeats a comment.
                    comments = Self.distinct(page.comments)
                    nextToken = page.nextToken
                    status = .loaded
                } else {
                    status = .turnedOff
                }
            } catch {
                if gen == generation, !Task.isCancelled { status = .error }
            }
        }
    }

    /// The next page, asked for as the list nears its end.
    func loadMore() {
        guard let token = nextToken, status == .loaded, !loadingMore else { return }
        let gen = generation
        loadingMore = true; moreFailed = false
        moreTask = Task {
            do {
                let page = try await InnerTube.shared.commentsPage(token: token)
                guard gen == generation else { return }
                let merged = Self.distinct(comments + page.comments)
                // A page with nothing new means the comments have looped: its token only leads round again.
                nextToken = merged.count == comments.count ? nil : page.nextToken
                comments = merged
                loadingMore = false
            } catch {
                guard gen == generation else { return }
                loadingMore = false; moreFailed = true
            }
        }
    }

    /// Opens or closes a comment's replies, loading them the first time.
    func toggleReplies(_ comment: CommentItem) {
        if let r = replies[comment.id], !r.items.isEmpty || r.loading {
            replies[comment.id]?.open.toggle()
            return
        }
        guard let token = comment.repliesToken else { return }
        loadReplies(comment.id, token, append: false)
    }

    func loadMoreReplies(_ commentId: String) {
        guard let r = replies[commentId], let token = r.nextToken, !r.loading else { return }
        loadReplies(commentId, token, append: true)
    }

    private func loadReplies(_ id: String, _ token: String, append: Bool) {
        var r = replies[id] ?? CommentReplies()
        r.open = true; r.loading = true
        replies[id] = r
        let gen = generation
        Task {
            do {
                let page = try await InnerTube.shared.commentsPage(token: token)
                guard gen == generation else { return }
                var r = replies[id] ?? CommentReplies()
                r.loading = false
                // distinct keeps a reply posted from the sheet from showing twice once its page loads.
                r.items = Self.distinct(append ? r.items + page.comments : page.comments)
                r.nextToken = page.nextToken
                r.nextLabel = page.nextLabel
                replies[id] = r
            } catch {
                guard gen == generation else { return }
                replies[id]?.loading = false
                replies[id]?.open = !(replies[id]?.items.isEmpty ?? true)
                toast = "Não foi possível carregar os comentários"
            }
        }
    }

    func toggleLike(_ id: String) {
        guard let c = find(id) else { return }
        react(c, c.likeState == .liked ? .none : .liked)
    }

    func toggleDislike(_ id: String) {
        guard let c = find(id) else { return }
        react(c, c.likeState == .disliked ? .none : .disliked)
    }

    /// Shows the target at once and sends it; a failure puts the comment back as it was.
    private func react(_ c: CommentItem, _ target: CommentLikeState) {
        guard !reacting.contains(c.id) else { return }
        let action: String? = switch target {
        case .liked: c.likeAction
        case .disliked: c.dislikeAction
        case .none: c.likeState == .liked ? c.unlikeAction : c.undislikeAction
        }
        guard let action else {
            // Signed in without a channel: YouTube offers no command to send.
            toast = "Crie um canal no YouTube para comentar"
            return
        }
        let before = c.likeState
        update(c.id) { $0.likeState = target }
        reacting.insert(c.id)
        Task {
            do { try await InnerTube.shared.performCommentAction(action) } catch {
                update(c.id) { $0.likeState = before }
                toast = "Erro"
            }
            reacting.remove(c.id)
        }
    }

    func startReply(_ id: String) {
        guard let c = find(id) else { return }
        guard c.replyParams != nil else {
            toast = "Crie um canal no YouTube para comentar"
            return
        }
        // A reply to a reply lands in the same thread, and threads are only drawn under their top-level comment.
        replyThreadId = comments.contains { $0.id == id } ? id
            : replies.first { $0.value.items.contains { $0.id == id } }?.key ?? id
        replyingTo = c
    }

    func cancelReply() { replyingTo = nil; replyThreadId = nil }

    /// Posts `text` as a comment, or as a reply. `onPosted` runs once YouTube has it, so the box
    /// keeps the text if posting fails.
    func post(_ text: String, onPosted: @escaping () -> Void) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !posting else { return }
        let target = replyingTo
        let threadId = replyThreadId ?? target?.id
        guard let params = target != nil ? target?.replyParams : header?.createParams else {
            toast = "Crie um canal no YouTube para comentar"
            return
        }
        let vid = videoId
        let avatar = header?.userAvatar
        posting = true
        Task {
            do {
                let made = target != nil
                    ? try await InnerTube.shared.createCommentReply(params: params, text: body)
                    : try await InnerTube.shared.createComment(params: params, text: body)
                // The track changed while this was sending: the list on screen now belongs to another one.
                guard videoId == vid else { return }
                // YouTube's answer normally carries the new comment; if it does not, show the text as sent.
                let posted = made ?? localComment(body, avatar)
                if target == nil || threadId == nil {
                    comments = Self.distinct([posted] + comments)
                } else if let threadId {
                    var thread: CommentReplies
                    if let existing = replies[threadId], !existing.items.isEmpty || existing.nextToken != nil {
                        thread = existing
                    } else {
                        // A thread never opened keeps its own token, so the replies already in it can still be loaded.
                        let root = comments.first { $0.id == threadId }
                        thread = CommentReplies(nextToken: root?.repliesToken, nextLabel: root?.repliesLabel)
                    }
                    thread.open = true
                    thread.items = Self.distinct([posted] + thread.items)
                    replies[threadId] = thread
                    replyingTo = nil; replyThreadId = nil
                }
                posting = false
                onPosted()
            } catch {
                guard videoId == vid else { return }
                posting = false
                toast = "Não foi possível publicar seu comentário"
            }
        }
    }

    private func localComment(_ text: String, _ avatar: URL?) -> CommentItem {
        localIds += 1
        return CommentItem(id: "local-\(localIds)", author: "", authorAvatar: avatar, authorChannelId: nil, isVerified: false,
                           isCreator: false, text: text, publishedTime: "", likeCount: "", likeCountLiked: "", likeState: .none,
                           isHearted: false, isPinned: false, repliesLabel: nil, repliesToken: nil, likeAction: nil,
                           unlikeAction: nil, dislikeAction: nil, undislikeAction: nil, replyParams: nil, replyPlaceholder: nil)
    }

    private func find(_ id: String) -> CommentItem? {
        comments.first { $0.id == id } ?? replies.values.lazy.compactMap { r in r.items.first { $0.id == id } }.first
    }

    private func update(_ id: String, _ change: (inout CommentItem) -> Void) {
        if let i = comments.firstIndex(where: { $0.id == id }) { change(&comments[i]) }
        for key in replies.keys {
            if let i = replies[key]?.items.firstIndex(where: { $0.id == id }) { change(&replies[key]!.items[i]) }
        }
    }

    private static func distinct(_ list: [CommentItem]) -> [CommentItem] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }
    }
}

// MARK: Sheet (CommentsBottomSheet.kt)

private enum CommentColors {
    static let container = Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x24 / 255)
    static let handle = Color(red: 0x47 / 255, green: 0x45 / 255, blue: 0x45 / 255)
    static let content = Color.white
    static let subtitle = Color(red: 0xB0 / 255, green: 0xB0 / 255, blue: 0xA0 / 255)
    /// The colour DescriptionView gives links and timestamps; "N replies" and "Show more replies" are links too.
    static let link = Color(red: 0, green: 0xB0 / 255, blue: 1)
}

/// YouTube Music's comments for the track playing. Opens half way and drags up to full height; the
/// comment box stays pinned to the bottom of whatever part of the sheet is showing. Reading needs no
/// account; writing (post, reply, like, dislike) asks to log in first when signed out. A timestamp
/// in a comment seeks the track, a link opens normally. `initialDraft` starts the box with text in it
/// (the SoundCloud style's emoji), for the video the sheet opened on only.
struct CommentsSheet: View {
    let videoId: String
    var initialDraft = ""
    let onTimestamp: (Double) -> Void
    @ObservedObject private var store = CommentsStore.shared
    @ObservedObject private var account = Account.shared
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent = .medium
    @State private var showLogInAlert = false
    @State private var showLogIn = false
    @State private var draftVideoId: String?

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(CommentColors.handle).frame(width: 32, height: 4).padding(.top, 8)
            HStack(spacing: 8) {
                Text("Comentários").font(Theme.titleMedium).foregroundStyle(CommentColors.content)
                if store.status == .loaded, let count = store.header?.countShort ?? store.header?.countText {
                    Text(count).font(Theme.bodyMedium).foregroundStyle(CommentColors.subtitle)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(icon: "xmark").font(.system(size: 20)).foregroundStyle(CommentColors.content).frame(width: 48, height: 48)
                }
            }
            .padding(.leading, 20).padding(.trailing, 8).padding(.top, 6)
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 20)
            content.frame(maxHeight: .infinity, alignment: .top)
        }
        .background(CommentColors.container.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if store.status == .loaded {
                // Keyed on the video: text typed for one track must not be sent to the next one.
                CommentInput(signedIn: account.isSignedIn,
                             initialDraft: store.videoId == draftVideoId ? initialDraft : "",
                             onFocus: { detent = .large },
                             onLogIn: { showLogIn = true })
                    .id(store.videoId)
            }
        }
        .overlay(alignment: .bottom) { toastView }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "simpmusic-seek", let s = Double(url.host ?? "") { onTimestamp(s); return .handled }
            return .systemAction
        })
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(8)
        .presentationBackground(CommentColors.container)
        .preferredColorScheme(.dark)
        .onAppear { draftVideoId = videoId }
        // The sheet follows the track: skipping while it is open loads the new one's comments.
        .task(id: videoId) { store.open(videoId) }
        .onChange(of: account.isSignedIn) { _, _ in store.open(videoId) }
        .alert("Iniciar sessão", isPresented: $showLogInAlert) {
            Button("Cancelar", role: .cancel) {}
            Button("Ir para a página de acesso") { showLogIn = true }
        } message: { Text("Entre no YouTube para comentar, responder e curtir comentários.") }
        .sheet(isPresented: $showLogIn) { LoginView() }
    }

    /// Signed out, every write asks to log in first.
    private func signedIn(_ write: () -> Void) {
        if account.isSignedIn { write() } else { showLogInAlert = true }
    }

    @ViewBuilder private var content: some View {
        switch store.status {
        case .loading:
            ProgressView().tint(CommentColors.content).padding(.top, 48)
        case .turnedOff:
            Text("Os comentários estão desativados").font(Theme.bodyMedium).foregroundStyle(CommentColors.subtitle).padding(.top, 48)
        case .error:
            VStack(spacing: 4) {
                Text("Não foi possível carregar os comentários").font(Theme.bodyMedium).foregroundStyle(CommentColors.subtitle)
                Button("Tentar novamente") { store.retry() }.foregroundStyle(CommentColors.content).font(Theme.poppins(14, .medium))
            }
            .padding(.top, 48)
        case .loaded:
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(store.comments.enumerated()), id: \.element.id) { index, comment in
                    CommentRow(comment: comment, avatar: 36, gap: 12, actions: rowActions) {
                        if let label = comment.repliesLabel {
                            Text(label).font(Theme.labelSmall).foregroundStyle(CommentColors.link).padding(.top, 8)
                                .onTapGesture { store.toggleReplies(comment) }
                        }
                        if let r = store.replies[comment.id], r.open { replies(comment.id, r) }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    // Load more as the list nears its end, as YouTube Music does.
                    .onAppear { if index >= store.comments.count - 4, !store.moreFailed { store.loadMore() } }
                }
                Group {
                    if store.moreFailed {
                        Button("Tentar novamente") { store.loadMore() }.foregroundStyle(CommentColors.content).font(Theme.poppins(14, .medium))
                    } else if store.nextToken != nil {
                        ProgressView().tint(CommentColors.subtitle).scaleEffect(0.75)
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        }
        .scrollIndicators(.visible)
    }

    @ViewBuilder private func replies(_ id: String, _ r: CommentReplies) -> some View {
        ForEach(r.items) { reply in
            CommentRow(comment: reply, avatar: 24, gap: 10, actions: rowActions) { EmptyView() }.padding(.top, 10)
        }
        if r.loading {
            ProgressView().tint(CommentColors.subtitle).scaleEffect(0.75).frame(maxWidth: .infinity).padding(.top, 10)
        } else if r.nextToken != nil, let label = r.nextLabel {
            Text(label).font(Theme.labelSmall).foregroundStyle(CommentColors.link).padding(.leading, 34).padding(.top, 8)
                .onTapGesture { store.loadMoreReplies(id) }
        }
    }

    private var rowActions: CommentRowActions {
        .init(onLike: { id in signedIn { store.toggleLike(id) } },
              onDislike: { id in signedIn { store.toggleDislike(id) } },
              onReply: { id in signedIn { store.startReply(id) } })
    }

    @ViewBuilder private var toastView: some View {
        if let message = store.toast {
            Text(message).font(Theme.bodySmall).foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.black.opacity(0.85), in: Capsule())
                .padding(.bottom, 90)
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(2))
                    store.toast = nil
                }
        }
    }
}

private struct CommentRowActions {
    let onLike: (String) -> Void
    let onDislike: (String) -> Void
    let onReply: (String) -> Void
}

private struct CommentRow<Footer: View>: View {
    let comment: CommentItem
    let avatar: CGFloat
    let gap: CGFloat
    let actions: CommentRowActions
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        HStack(alignment: .top, spacing: gap) {
            AsyncImage(url: comment.authorAvatar) { $0.resizable().scaledToFill() } placeholder: { CommentColors.handle }
                .frame(width: avatar, height: avatar).clipShape(Circle())
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    if !comment.author.isEmpty {
                        Text(comment.author).lineLimit(1).truncationMode(.tail)
                    }
                    if comment.isVerified {
                        Image("ms.CheckCircle").font(.system(size: 12)).padding(.leading, 3)
                    }
                    if !comment.publishedTime.isEmpty {
                        Text(comment.author.isEmpty ? comment.publishedTime : " · \(comment.publishedTime)").lineLimit(1).layoutPriority(1)
                    }
                }
                .font(Theme.bodySmall).foregroundStyle(CommentColors.subtitle)
                CommentText(text: comment.text).padding(.top, 4)
                HStack(spacing: 14) {
                    let liked = comment.likeState == .liked
                    Button { actions.onLike(comment.id) } label: {
                        HStack(spacing: 6) {
                            Image(liked ? "ms.ThumbUp" : "ms.ThumbUpOutline").font(.system(size: 16))
                            let count = liked ? comment.likeCountLiked : comment.likeCount
                            if !count.isEmpty { Text(count).font(Theme.bodySmall) }
                        }
                        .foregroundStyle(liked ? CommentColors.content : CommentColors.subtitle).padding(4)
                    }
                    let disliked = comment.likeState == .disliked
                    Button { actions.onDislike(comment.id) } label: {
                        Image(disliked ? "ms.ThumbDown" : "ms.ThumbDownOutline").font(.system(size: 16))
                            .foregroundStyle(disliked ? CommentColors.content : CommentColors.subtitle).padding(4)
                    }
                    Button { actions.onReply(comment.id) } label: {
                        Text("Responder").font(Theme.labelSmall).foregroundStyle(CommentColors.subtitle).padding(4)
                    }
                    // The creator's heart: the same red heart the app's like uses.
                    if comment.isHearted {
                        Image(systemName: "heart.fill").font(.system(size: 12))
                            .foregroundStyle(Color(red: 0xD1 / 255, green: 0, blue: 0))
                    }
                }
                .buttonStyle(.plain).padding(.top, 4)
                footer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// DescriptionView(limitLine = 4, showMoreOnlyWhenOverflowing = true): timestamps seek the track,
/// links open normally, and "Mais"/"Menos" shows only when the text runs past four lines.
private struct CommentText: View {
    let text: String
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shortHeight: CGFloat = 0

    var body: some View {
        let attributed = Self.attributed(text)
        VStack(alignment: .leading, spacing: 2) {
            Text(attributed).font(Theme.bodyMedium).foregroundStyle(CommentColors.content)
                .lineLimit(expanded ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in Color.clear.onAppear { if !expanded { shortHeight = g.size.height } } })
                .background(
                    Text(attributed).font(Theme.bodyMedium).fixedSize(horizontal: false, vertical: true).hidden()
                        .background(GeometryReader { g in Color.clear.onAppear { fullHeight = g.size.height } }),
                    alignment: .topLeading)
            if fullHeight > shortHeight + 1 || expanded {
                Text(expanded ? "Menos" : "Mais").font(Theme.labelSmall).foregroundStyle(Color(white: 0.83))
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() } }
            }
        }
    }

    /// TIMESTAMP_REGEX and the URL rule of DescriptionView.
    static func attributed(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        let ns = text as NSString
        let pattern = #"(\d+):(\d+)(?::(\d+))?|https?://(?:[^\s()]|\([^\s()]*\))+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return out }
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let r = Range(m.range, in: text),
                  let lo = AttributedString.Index(r.lowerBound, within: out),
                  let hi = AttributedString.Index(r.upperBound, within: out) else { continue }
            let word = String(text[r])
            let url: URL?
            if word.hasPrefix("http") {
                url = URL(string: word)
            } else {
                let parts = word.split(separator: ":").compactMap { Double($0) }
                let seconds = parts.reduce(0) { $0 * 60 + $1 }
                url = URL(string: "simpmusic-seek://\(Int(seconds))")
            }
            guard let url else { continue }
            out[lo ..< hi].link = url
            out[lo ..< hi].foregroundColor = CommentColors.link
        }
        return out
    }
}

private struct CommentInput: View {
    let signedIn: Bool
    let initialDraft: String
    let onFocus: () -> Void
    let onLogIn: () -> Void
    @ObservedObject private var store = CommentsStore.shared
    @State private var text = ""
    @State private var seeded = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            if !signedIn {
                HStack {
                    Text("Entre para comentar, responder e curtir").font(Theme.bodyMedium).foregroundStyle(CommentColors.subtitle)
                    Spacer()
                    Button("Iniciar sessão", action: onLogIn).font(Theme.poppins(14, .medium)).foregroundStyle(CommentColors.content)
                        .padding(.horizontal, 12).frame(height: 40)
                }
                .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 4)
            } else {
                signedInInput
            }
        }
        .background(CommentColors.container)
        .onAppear { if !seeded { text = initialDraft; seeded = true } }
    }

    private var signedInInput: some View {
        VStack(spacing: 0) {
            if let target = store.replyingTo {
                HStack {
                    Text("Respondendo a \(target.author)").font(Theme.bodySmall).foregroundStyle(CommentColors.subtitle).lineLimit(1)
                    Spacer()
                    Button { store.cancelReply() } label: {
                        Image(icon: "xmark").font(.system(size: 16)).foregroundStyle(CommentColors.subtitle).padding(4)
                    }
                }
                .padding(.leading, 18).padding(.trailing, 12).padding(.top, 8)
            }
            HStack(spacing: 12) {
                AsyncImage(url: store.header?.userAvatar) { $0.resizable().scaledToFill() } placeholder: { CommentColors.handle }
                    .frame(width: 32, height: 32).clipShape(Circle())
                let placeholder = store.replyingTo?.replyPlaceholder ?? store.header?.placeholder ?? ""
                TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(CommentColors.subtitle), axis: .vertical)
                    .lineLimit(1 ... 4)
                    .font(Theme.bodyMedium).foregroundStyle(CommentColors.content).tint(CommentColors.content)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(CommentColors.content.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
                    .onChange(of: focused) { _, f in if f { onFocus() } }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if store.posting {
                        ProgressView().tint(CommentColors.content).frame(width: 44, height: 44)
                    } else {
                        Button(action: send) {
                            Image("ms.Send").font(.system(size: 22)).foregroundStyle(CommentColors.content).frame(width: 44, height: 44)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .onChange(of: store.replyingTo?.id) { _, id in if id != nil { focused = true } }
        }
    }

    private func send() {
        guard !store.posting else { return }
        store.post(text) { text = "" }
    }
}

/// YouTube-compatible timestamps, including hour-long tracks (soundCloudCommentTimestamp).
func soundCloudCommentTimestamp(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let s = String(format: "%02d", total % 60)
    let m = total / 60
    return m < 60 ? String(format: "%02d:", m) + s : "\(m / 60):" + String(format: "%02d:", m % 60) + s
}

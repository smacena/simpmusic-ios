import Foundation

/// YouTube Music's comments, ported from CommentsPage.kt / CommentsResponse.kt: a thread carries
/// only keys, and the comment itself (text, author, counts) and its toolbar (like state; the like,
/// dislike and reply commands) arrive as frameworkUpdates mutations under those keys.
enum CommentLikeState { case none, liked, disliked }

struct CommentItem: Identifiable, Equatable {
    let id: String
    var author: String
    var authorAvatar: URL?
    var authorChannelId: String?
    var isVerified: Bool
    var isCreator: Bool
    var text: String
    var publishedTime: String
    var likeCount: String
    /// What the count reads once this account likes it ("4" → "5"); YouTube sends it ready.
    var likeCountLiked: String
    var likeState: CommentLikeState
    var isHearted: Bool
    var isPinned: Bool
    /// "41 replies", in the request's language.
    var repliesLabel: String?
    var repliesToken: String?
    var likeAction: String?
    var unlikeAction: String?
    var dislikeAction: String?
    var undislikeAction: String?
    var replyParams: String?
    var replyPlaceholder: String?
}

struct CommentsHeader: Equatable {
    /// "24,146 Comments"
    var countText: String?
    /// "24K"
    var countShort: String?
    /// Nil when YouTube offers this request no comment box: signed out, or no channel.
    var createParams: String?
    var placeholder: String?
    var userAvatar: URL?
}

struct CommentsPage {
    var header: CommentsHeader?
    var comments: [CommentItem]
    var nextToken: String?
    var nextLabel: String?
}

enum CommentsParser {
    typealias J = [String: Any]

    /// The token behind the watch page's Comments tab: told apart by type (the only tab holding a
    /// section list that reloads from a continuation), never by its translated title.
    static func commentsTabToken(_ next: J) -> String? {
        let tabs = ((((next["contents"] as? J)?["singleColumnMusicWatchNextResultsRenderer"] as? J)?["tabbedRenderer"] as? J)?["watchNextTabbedResultsRenderer"] as? J)?["tabs"] as? [J] ?? []
        for tab in tabs {
            let conts = (((tab["tabRenderer"] as? J)?["content"] as? J)?["sectionListRenderer"] as? J)?["continuations"] as? [J] ?? []
            for c in conts {
                if let token = (c["reloadContinuationData"] as? J)?["continuation"] as? String { return token }
            }
        }
        return nil
    }

    static func parse(_ response: J) -> CommentsPage {
        let entities = entityMap(response)
        var page = CommentsPage(header: nil, comments: [], nextToken: nil, nextLabel: nil)
        let endpoints = response["onResponseReceivedEndpoints"] as? [J] ?? []
        let items = endpoints.flatMap { ep -> [J] in
            let holder = (ep["reloadContinuationItemsCommand"] ?? ep["appendContinuationItemsAction"]) as? J
            return holder?["continuationItems"] as? [J] ?? []
        }
        for item in items {
            if let h = item["commentsHeaderRenderer"] as? J { page.header = header(h) }
            if let thread = item["commentThreadRenderer"] as? J {
                let replies = (thread["replies"] as? J)?["commentRepliesRenderer"] as? J
                let label = runsText(findObject("text", in: replies?["viewReplies"]))
                // Inside a thread every continuation is its replies; only a top-level one is the next page.
                let sub = (replies?["subThreads"] as? [J] ?? []) + (replies?["contents"] as? [J] ?? [])
                let token = sub.lazy.compactMap { ($0["continuationItemRenderer"] as? J).flatMap(continuationToken) }.first
                if let vm = (thread["commentViewModel"] as? J)?["commentViewModel"] as? J,
                   let c = comment(vm, entities, repliesLabel: label, repliesToken: token) { page.comments.append(c) }
            }
            if let vm = item["commentViewModel"] as? J, let c = comment(vm, entities, repliesLabel: nil, repliesToken: nil) {
                page.comments.append(c)
            }
            if let cont = item["continuationItemRenderer"] as? J {
                page.nextToken = continuationToken(cont)
                page.nextLabel = runsText(findObject("text", in: cont["button"]))
            }
        }
        return page
    }

    /// The comment create_comment* just made; when its keys cannot be found under `actions`, the
    /// first comment in the mutations is it.
    static func parseCreated(_ response: J) -> CommentItem? {
        let entities = entityMap(response)
        var keys: J?
        for action in response["actions"] as? [Any] ?? [] {
            if let o = findObjectWith("commentKey", in: action) {
                keys = ["commentId": o["commentId"] as Any, "commentKey": o["commentKey"] as Any,
                        "toolbarStateKey": o["toolbarStateKey"] as Any, "toolbarSurfaceKey": o["toolbarSurfaceKey"] as Any]
                break
            }
        }
        if keys == nil, let key = entities.first(where: { $0.value["commentEntityPayload"] != nil })?.key {
            keys = ["commentKey": key]
        }
        return keys.flatMap { comment($0, entities, repliesLabel: nil, repliesToken: nil) }
    }

    private static func entityMap(_ response: J) -> [String: J] {
        let muts = ((response["frameworkUpdates"] as? J)?["entityBatchUpdate"] as? J)?["mutations"] as? [J] ?? []
        var map: [String: J] = [:]
        for m in muts { if let k = m["entityKey"] as? String, let p = m["payload"] as? J { map[k] = p } }
        return map
    }

    private static func header(_ h: J) -> CommentsHeader {
        let box = (h["createRenderer"] as? J)?["commentSimpleboxRenderer"] as? J
        let thumbs = (box?["authorThumbnail"] as? J)?["thumbnails"] as? [J]
        return CommentsHeader(
            countText: runsText(h["countText"] as? J),
            countShort: runsText(h["commentsCount"] as? J),
            createParams: findString("createCommentParams", in: box?["submitButton"]),
            placeholder: runsText(box?["placeholderText"] as? J),
            userAvatar: (thumbs?.last?["url"] as? String).flatMap(URL.init(string:)))
    }

    private static func comment(_ vm: J, _ entities: [String: J], repliesLabel: String?, repliesToken: String?) -> CommentItem? {
        guard let key = vm["commentKey"] as? String, let entity = entities[key]?["commentEntityPayload"] as? J else { return nil }
        let props = entity["properties"] as? J
        guard let id = (vm["commentId"] as? String) ?? (props?["commentId"] as? String) else { return nil }
        let state = (vm["toolbarStateKey"] as? String).flatMap { entities[$0]?["engagementToolbarStateEntityPayload"] as? J }
        let surface = (vm["toolbarSurfaceKey"] as? String).flatMap { entities[$0]?["engagementToolbarSurfaceEntityPayload"] as? J }
        let author = entity["author"] as? J
        let toolbar = entity["toolbar"] as? J
        let likeCount = toolbar?["likeCountNotliked"] as? String ?? ""
        func action(_ k: String) -> String? { findString("action", in: findObject("performCommentActionEndpoint", in: surface?[k])) }
        return CommentItem(
            id: id,
            author: author?["displayName"] as? String ?? "",
            authorAvatar: (author?["avatarThumbnailUrl"] as? String).flatMap(URL.init(string:)),
            authorChannelId: author?["channelId"] as? String,
            isVerified: author?["isVerified"] as? Bool == true,
            isCreator: author?["isCreator"] as? Bool == true,
            text: (props?["content"] as? J)?["content"] as? String ?? "",
            publishedTime: props?["publishedTime"] as? String ?? "",
            likeCount: likeCount,
            likeCountLiked: toolbar?["likeCountLiked"] as? String ?? likeCount,
            likeState: state?["likeState"] as? String == "TOOLBAR_LIKE_STATE_LIKED" ? .liked
                : state?["likeState"] as? String == "TOOLBAR_LIKE_STATE_DISLIKED" ? .disliked : .none,
            isHearted: state?["heartState"] as? String == "TOOLBAR_HEART_STATE_HEARTED",
            isPinned: vm["pinnedText"] != nil,
            repliesLabel: repliesLabel,
            repliesToken: repliesToken,
            likeAction: action("likeCommand"),
            unlikeAction: action("unlikeCommand"),
            dislikeAction: action("dislikeCommand"),
            undislikeAction: action("undislikeCommand"),
            replyParams: findString("createReplyParams", in: surface?["replyCommand"]),
            replyPlaceholder: runsText(findObject("placeholderText", in: surface?["replyCommand"])))
    }

    private static func continuationToken(_ c: J) -> String? {
        findString("token", in: c["continuationEndpoint"]) ?? findString("token", in: c["button"])
    }

    /// "runs" joined, or "simpleText".
    static func runsText(_ o: J?) -> String? {
        guard let o else { return nil }
        if let s = o["simpleText"] as? String { return s }
        let text = (o["runs"] as? [J] ?? []).map { $0["text"] as? String ?? "" }.joined()
        return text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : text
    }

    /// The first string under `key`, at any depth.
    static func findString(_ key: String, in node: Any?) -> String? {
        if let o = node as? J {
            if let s = o[key] as? String { return s }
            for v in o.values { if let s = findString(key, in: v) { return s } }
        } else if let a = node as? [Any] {
            for v in a { if let s = findString(key, in: v) { return s } }
        }
        return nil
    }

    /// The first object under `key`, at any depth.
    static func findObject(_ key: String, in node: Any?) -> J? {
        if let o = node as? J {
            if let r = o[key] as? J { return r }
            for v in o.values { if let r = findObject(key, in: v) { return r } }
        } else if let a = node as? [Any] {
            for v in a { if let r = findObject(key, in: v) { return r } }
        }
        return nil
    }

    /// The first object that has `key` itself, at any depth.
    static func findObjectWith(_ key: String, in node: Any?) -> J? {
        if let o = node as? J {
            if o[key] != nil { return o }
            for v in o.values { if let r = findObjectWith(key, in: v) { return r } }
        } else if let a = node as? [Any] {
            for v in a { if let r = findObjectWith(key, in: v) { return r } }
        }
        return nil
    }
}

extension InnerTube {
    /// A track's comments: the first page of the Comments tab and its header. Nil when the track
    /// has none (comments turned off, or a live stream that only has its chat).
    func comments(videoId: String) async throws -> CommentsPage? {
        let next = try await post("next", client: Self.webRemix, body: ["videoId": videoId])
        guard let token = CommentsParser.commentsTabToken(next) else { return nil }
        let page = CommentsParser.parse(try await post("next", client: Self.webRemix, body: ["continuation": token]))
        return page.header != nil || !page.comments.isEmpty ? page : nil
    }

    /// Whatever a comments token loads: the next page, a thread's replies, or more of them.
    func commentsPage(token: String) async throws -> CommentsPage {
        CommentsParser.parse(try await post("next", client: Self.webRemix, body: ["continuation": token]))
    }

    func createComment(params: String, text: String) async throws -> CommentItem? {
        CommentsParser.parseCreated(try await post("comment/create_comment", client: Self.webRemix,
                                                   body: ["createCommentParams": params, "commentText": text]))
    }

    func createCommentReply(params: String, text: String) async throws -> CommentItem? {
        CommentsParser.parseCreated(try await post("comment/create_comment_reply", client: Self.webRemix,
                                                   body: ["createReplyParams": params, "commentText": text]))
    }

    /// Like, dislike, or undo either: `action` is the token the comment's toolbar carries for it.
    func performCommentAction(_ action: String) async throws {
        _ = try await post("comment/perform_comment_action", client: Self.webRemix, body: ["actions": [action]])
    }
}

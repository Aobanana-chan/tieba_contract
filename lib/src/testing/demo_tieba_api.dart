/// 测试与演示用的内存后端。
///
/// 实现 [TiebaApi]，返回一组可交互的本地数据，覆盖首页、吧、贴、消息、
/// 搜索、收藏、话题与个人资料等场景，不访问网络。
/// 通过 `package:tieba_contract/testing.dart` 导出。
library;

import 'dart:math' as math;

import '../../tieba_contract.dart';

part 'demo_seed.dart';
part 'demo_avatars.dart';
part 'demo_chat.dart';

/// 不联网的 [TiebaApi] 实现。
///
/// [loggedIn] 控制初始登录态；接上 [TiebaApiHost] 的回调后，可接收签到、
/// 回复等操作的通知。
///
/// 同时实现可选的 [TiebaChatApi]，用内存状态机演示私信会话、发送、
/// 未读与已读，不模拟真实 socket 帧。
class DemoTiebaApi
    implements
        TiebaApi,
        TiebaChatApi,
        TiebaNotificationApi,
        TiebaReportRecordApi {
  DemoTiebaApi({
    this.loggedIn = true,
    this.latency = const Duration(milliseconds: 120),
    TiebaApiHost? host,
  }) : _host = host {
    final KeyValueStore? store = host?.deviceIdStore;
    if (store != null) {
      // 用户主动退出后保持未登录，不再自动登录。
      final bool hasAccountList =
          store.getString('tiebanana.accounts.v1') != null;
      final bool hasCurrentUid = store.getString('uid') != null;
      if (store.getString('demo.loggedOut') == '1' ||
          (hasAccountList && !hasCurrentUid)) {
        loggedIn = false;
      }
    }
    _seedThreads = _buildThreadSeeds();
    for (final _ThreadSeed seed in _seedThreads) {
      _catalog[seed.tid] = seed;
    }
    _likes = <String, LikeForumInfo>{
      for (final _ForumSeed forum in _forums.take(6))
        forum.fid: LikeForumInfo(
          forumId: forum.fid,
          forumName: forum.name,
          avatar: forum.avatar,
          levelId: '${forum.level}',
          isSign: forum.name == '孙笑川' || forum.name == '碧蓝航线' ? '1' : '0',
        ),
    };
    _storedTids.addAll(<String>[
      '8301124590',
      '8324419027',
      '8334012580',
      '8347721055',
    ]);
  }

  /// 演示用登录态（可通过 [logout] / [applyWebviewLogin] 切换）。
  bool loggedIn;

  /// 每个接口的模拟延迟；设为 [Duration.zero] 可立即返回。
  final Duration latency;

  final TiebaApiHost? _host;

  late final List<_ThreadSeed> _seedThreads;
  final Map<String, _ThreadSeed> _catalog = <String, _ThreadSeed>{};
  final Map<String, _ForumSeed> _extraForums = <String, _ForumSeed>{};
  final Map<String, List<_ThreadSeed>> _forumThreadCache =
      <String, List<_ThreadSeed>>{};
  final Map<String, List<_ThreadSeed>> _topicThreadCache =
      <String, List<_ThreadSeed>>{};
  final Map<String, TiebaTopicDetail> _topicMeta = <String, TiebaTopicDetail>{};
  final Set<String> _storedTids = <String>{};
  final Set<String> _likedPosts = <String>{};
  final Set<String> _dislikedPosts = <String>{};
  final Map<String, Set<int>> _pollSelections = <String, Set<int>>{};
  late final Map<String, LikeForumInfo> _likes;

  /// 私信会话按 peer uid 保存在内存里；DemoTiebaApi 实例本身按账号重建，
  /// 因此不同账号不会共享同一份会话。
  final Map<String, _DemoChatState> _chatStates = <String, _DemoChatState>{};
  bool _chatSeeded = false;
  int _chatMid = 1000;

  List<_ThreadSeed>? _recommendSeeds;

  String _profileName = _me.name;
  String _profileIntro = _me.intro;
  String _profileSex = '${_me.sex}';
  String _profileAvatar = _me.avatar;

  List<_ThreadSeed> _ensureForumThreads(String rawKeyword,
      {bool good = false}) {
    final String kw = _normalizeForum(rawKeyword);
    final String key = '$kw|$good';
    return _forumThreadCache.putIfAbsent(key, () {
      final List<_ThreadSeed> seeds = <_ThreadSeed>[
        for (final _ThreadSeed seed in _seedThreads)
          if (seed.forumName == kw && seed.isGood == good) seed,
      ];
      for (int i = 0; i < 24; i++) {
        seeds.add(_generatedSeed(kw, i, good: good));
      }
      seeds.sort((_ThreadSeed a, _ThreadSeed b) {
        if (a.isTop != b.isTop) {
          return a.isTop ? -1 : 1;
        }
        return a.lastReplyAgo.compareTo(b.lastReplyAgo);
      });
      return seeds;
    });
  }

  List<_ThreadSeed> _recommendPool() {
    final List<_ThreadSeed>? cached = _recommendSeeds;
    if (cached != null) return cached;
    final List<_ThreadSeed> seeds = <_ThreadSeed>[..._seedThreads];
    for (int i = 0; i < 40; i++) {
      final _ForumSeed forum = _forums[i % _forums.length];
      seeds.add(_generatedSeed(forum.name, 100 + i));
    }
    seeds.sort((_ThreadSeed a, _ThreadSeed b) =>
        a.lastReplyAgo.compareTo(b.lastReplyAgo));
    _recommendSeeds = seeds;
    return seeds;
  }

  _ThreadSeed _seedFor(String tid) {
    final _ThreadSeed? cached = _catalog[tid];
    if (cached != null) return cached;
    final _ThreadSeed seed = _standaloneSeed(tid);
    _catalog[tid] = seed;
    return seed;
  }

  _ThreadSeed _standaloneSeed(String tid) {
    final int salt = _stableHash(tid);
    final _Persona author = _personas[salt % _personas.length];
    return _ThreadSeed(
      tid: tid,
      fid: '1',
      forumName: '生活',
      title: '最近整理的一些碎片',
      author: author,
      createdAgo: Duration(hours: 2 + salt % 30),
      lastReplyAgo: Duration(minutes: 3 + salt % 40),
      views: 420 + salt % 3200,
      replies: 12 + salt % 24,
      agrees: 18 + salt % 80,
      disagrees: salt % 3,
      simplePostIds: true,
      posts: <_PostSeed>[
        _post(
          author,
          <TiebaPostContent>[
            _text('把最近拍到的、想到的随手记在这里，不一定有主题。'),
          ],
          agree: 18 + salt % 40,
          ip: _ipLocations[salt % _ipLocations.length],
        ),
        _post(
          _personas[(salt + 3) % _personas.length],
          <TiebaPostContent>[_text('先坐下了，等更新。')],
          agree: 6,
          ip: '浙江',
        ),
        _post(
          _personas[(salt + 7) % _personas.length],
          <TiebaPostContent>[_text('这个视角挺有意思的。')],
          agree: 4,
          ip: '江苏',
        ),
        _post(
          _personas[(salt + 11) % _personas.length],
          <TiebaPostContent>[_text('收藏了，慢慢看。')],
          agree: 2,
          ip: '上海',
        ),
        _post(
          _personas[(salt + 13) % _personas.length],
          <TiebaPostContent>[_text('有没有后续？')],
          agree: 1,
          ip: '四川',
        ),
        _post(
          _personas[(salt + 17) % _personas.length],
          <TiebaPostContent>[_text('帮顶。')],
          agree: 0,
          ip: '北京',
        ),
      ],
    );
  }

  _ThreadSeed _generatedSeed(String rawKeyword, int index,
      {bool good = false}) {
    final String kw = _normalizeForum(rawKeyword);
    final _ForumSeed forum = _ensureForum(kw);
    final int salt = _stableHash('$kw|$index|$good');
    final _Persona author = _personas[salt % _personas.length];
    final String title = _titleFor(kw, index, good: good);
    final String tid = _stableTid('$kw|$index|$good');
    final _ThreadSeed seed = _ThreadSeed(
      tid: tid,
      fid: forum.fid,
      forumName: forum.name,
      title: title,
      author: author,
      createdAgo: Duration(minutes: 40 + (index * 137) % (60 * 24 * 5)),
      lastReplyAgo: Duration(minutes: 2 + (index * 13) % (60 * 24)),
      views: 320 + (index * 937) % 26000,
      replies: 6 + (index * 11) % 180,
      agrees: 8 + (index * 19) % 360,
      disagrees: index % 7,
      isGood: good,
      posts: <_PostSeed>[
        _post(
          author,
          <TiebaPostContent>[
            _text(_openingFor(kw, index)),
            if (index % 3 == 0)
              _photo(_photoKeys[(index + _stableHash(kw)) % _photoKeys.length]),
          ],
          subs: <_SubSeed>[
            _SubSeed(
              _personas[(salt + 5) % _personas.length],
              _fillerSubReplies[index % _fillerSubReplies.length],
              agree: index % 9,
            ),
          ],
          agree: 8 + (index * 19) % 360,
          ip: _ipLocations[index % _ipLocations.length],
        ),
        _post(
          _personas[(salt + 3) % _personas.length],
          <TiebaPostContent>[
            _text(_fillerReplies[index % _fillerReplies.length]),
          ],
          agree: index % 30,
          ip: _ipLocations[(index + 2) % _ipLocations.length],
        ),
        _post(
          _personas[(salt + 8) % _personas.length],
          <TiebaPostContent>[
            _text(_fillerReplies[(index + 6) % _fillerReplies.length]),
          ],
          agree: index % 18,
          ip: _ipLocations[(index + 5) % _ipLocations.length],
        ),
      ],
    );
    _catalog[tid] = seed;
    return seed;
  }

  _ForumSeed _ensureForum(String rawKeyword) {
    final String kw = _normalizeForum(rawKeyword);
    for (final _ForumSeed forum in _forums) {
      if (forum.name == kw) return forum;
    }
    final _ForumSeed? extra = _extraForums[kw];
    if (extra != null) return extra;
    final int salt = _stableHash(kw);
    final _ForumSeed created = _ForumSeed(
      fid: '${9000 + salt % 999}',
      name: kw,
      avatar: 'https://picsum.photos/seed/tieba-${salt % 997}/200/200',
      brief: '$kw相关的话题与日常',
      member: 12000 + salt % 980000,
      post: 30000 + salt % 4200000,
      level: salt % 12 + 1,
      levelName: '${salt % 12 + 1}级',
    );
    _extraForums[kw] = created;
    return created;
  }

  _Persona _personaByUid(String uid) {
    if (uid == _me.uid) {
      return _Persona(
        uid: _me.uid,
        username: _me.username,
        name: _profileName,
        avatar: _profileAvatar,
        intro: _profileIntro,
        sex: int.tryParse(_profileSex) ?? _me.sex,
        level: _me.level,
      );
    }
    for (final _Persona persona in _personas) {
      if (persona.uid == uid) return persona;
    }
    final int salt = _stableHash(uid);
    return _Persona(
      uid: uid,
      username: 'tb_${uid.hashCode.abs()}',
      name: '贴吧用户_${salt % 9999}',
      avatar: _demoAvatars[salt % _demoAvatars.length],
      intro: '',
      sex: salt.isEven ? 1 : 2,
      level: 1 + salt % 12,
    );
  }

  List<_PostSeed> _postsFor(_ThreadSeed seed) {
    final int total =
        math.max(seed.posts.length, math.min(seed.replies + 1, 240));
    final List<_PostSeed> posts = <_PostSeed>[...seed.posts];
    for (int i = posts.length; i < total; i++) {
      posts.add(_fillerPost(seed, i));
    }
    return posts;
  }

  _PostSeed _fillerPost(_ThreadSeed seed, int index) {
    final int salt = _stableHash('${seed.tid}-$index');
    final _Persona author = _personas[salt % _personas.length];
    final int agree = salt % 24;
    return _post(
      author,
      <TiebaPostContent>[
        _text(_fillerReplies[salt % _fillerReplies.length]),
      ],
      agree: agree,
      ip: _ipLocations[(salt ~/ 3) % _ipLocations.length],
    );
  }

  String _postId(_ThreadSeed seed, int index) => seed.simplePostIds
      ? '${index + 1}'
      : '${seed.tid}${(index + 1).toString().padLeft(3, '0')}';

  TiebaThreadPagePost _buildPost(
      _ThreadSeed seed, int index, _PostSeed source) {
    final String id = _postId(seed, index);
    final bool liked = _likedPosts.contains(id);
    final bool disliked = _dislikedPosts.contains(id);
    final List<TiebaSubPost> subs = _buildSubPosts(seed, id, index, source);
    return TiebaThreadPagePost(
      id: id,
      title: '',
      floor: '${index + 1}',
      lbsInfo: source.lbs,
      ipLocation: source.ip,
      poll: index == 0 ? _pollOf(seed) : null,
      hasPoll: index == 0 && seed.poll != null,
      subPostList: subs,
      subPostNumber: '${subs.length}',
      agreeNum: '${source.agree + (liked ? 1 : 0)}',
      disagreeNum: '${source.disagree + (disliked ? 1 : 0)}',
      hasAgree: liked ? '1' : '0',
      agreeType: disliked ? '5' : (liked ? '2' : '0'),
      content: source.parts,
      createTime: _unixAgo(seed.createdAgo + Duration(minutes: index * 4)),
      isFirstFloor: index == 0,
      isInnerFloor: false,
      portrait: source.author.avatar,
      uid: source.author.uid,
      nameShow: source.author.name,
      username: source.author.username,
    );
  }

  List<TiebaSubPost> _buildSubPosts(
      _ThreadSeed seed, String postId, int index, _PostSeed source) {
    final List<_SubSeed> sources = source.subs.isNotEmpty
        ? source.subs
        : <_SubSeed>[
            for (int i = 0; i < 3; i++)
              _SubSeed(
                _personas[(index + i + 2) % _personas.length],
                _fillerSubReplies[(index + i) % _fillerSubReplies.length],
                agree: (index * 3 + i) % 12,
              ),
          ];
    return <TiebaSubPost>[
      for (int i = 0; i < sources.length; i++)
        TiebaSubPost(
          id: '${postId}_s${i + 1}',
          title: '',
          isVoice: false,
          agreeNum: '${sources[i].agree}',
          disagreeNum: '0',
          hasAgree: '0',
          agreeType: '0',
          content: <TiebaPostContent>[
            TiebaTextContent(
              text: sources[i].text,
              uid: sources[i].author.uid,
            ),
          ],
          createTime:
              _unixAgo(seed.createdAgo + Duration(minutes: index * 4 + i + 1)),
          isInnerFloor: true,
          portrait: sources[i].author.avatar,
          uid: sources[i].author.uid,
          nameShow: sources[i].author.name,
          username: sources[i].author.username,
        ),
    ];
  }

  TiebaPoll? _pollOf(_ThreadSeed seed) {
    final _PollSeed? source = seed.poll;
    if (source == null) return null;
    final Set<int> selected =
        _pollSelections.putIfAbsent(seed.tid, () => <int>{});
    final int totalVotes = source.options
        .fold<int>(0, (int sum, _PollOptionSeed o) => sum + o.votes);
    return TiebaPoll(
      title: source.title,
      multiple: source.multiple,
      participantCount: source.participants,
      totalVotes: totalVotes,
      optionCount: source.options.length,
      hasVoted: selected.isNotEmpty,
      selectedIds: selected,
      endTime:
          DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch ~/
              1000,
      options: <TiebaPollOption>[
        for (final _PollOptionSeed option in source.options)
          TiebaPollOption(
            id: option.id,
            text: option.text,
            votes: option.votes,
            hasVoted: selected.contains(option.id),
          ),
      ],
    );
  }

  TiebaThreadInfo _threadInfo(_ThreadSeed seed) => TiebaThreadInfo(
        id: seed.tid,
        title: seed.title,
        fname: seed.forumName,
        createTime: _unixAgo(seed.createdAgo),
        lastTimeInt: _unixAgo(seed.lastReplyAgo),
        viewNum: '${seed.views}',
        replyNum: '${seed.replies}',
        agreeNum: '${seed.agrees}',
        disagreeNum: '${seed.disagrees}',
        isTop: seed.isTop,
        author: seed.author.author(),
        firstPostContent: seed.posts.first.parts,
      );

  TiebaThreadInfo _replyThreadInfo(_ThreadSeed seed, int postIndex) {
    final _PostSeed reply = seed.posts[postIndex];
    return TiebaThreadInfo(
      id: seed.tid,
      title: '回复：${seed.title}',
      fname: seed.forumName,
      createTime: _unixAgo(seed.createdAgo + Duration(minutes: postIndex * 4)),
      lastTimeInt: _unixAgo(seed.lastReplyAgo),
      viewNum: '${seed.views}',
      replyNum: '${seed.replies}',
      agreeNum: '${reply.agree}',
      disagreeNum: '${reply.disagree}',
      isTop: false,
      isReply: true,
      originTitle: seed.title,
      replyPostId: _postId(seed, postIndex),
      author: reply.author.author(),
      firstPostContent: reply.parts,
    );
  }

  TiebaForumHeader _forumHeader(_ForumSeed forum) {
    final LikeForumInfo? liked = _likes[forum.fid];
    return TiebaForumHeader(
      avatar: forum.avatar,
      name: forum.name,
      levelupScore: '${1200 + forum.level * 80}',
      curScore: '${3400 + forum.level * 120}',
      isLike: liked != null,
      isSigned: liked?.isSign == '1',
      fid: forum.fid,
      levelId: '${liked == null ? 1 : forum.level}',
      levelName: '${liked == null ? 1 : forum.level}级',
      memberNum: '${forum.member}',
      postNum: '${forum.post}',
      goodClassify: <TiebaGoodPostClassify>[
        TiebaGoodPostClassify(classId: '1', className: '公告'),
        TiebaGoodPostClassify(classId: '2', className: '攻略'),
        TiebaGoodPostClassify(classId: '3', className: '晒图'),
      ],
    );
  }

  List<TiebaForumTab> _forumTabs() => <TiebaForumTab>[
        const TiebaForumTab(
          id: 'main',
          type: 'main',
          name: '看帖',
          isDefault: true,
          isGeneralTab: true,
        ),
        const TiebaForumTab(
          id: 'hot',
          type: 'hot',
          name: '热门',
          isGeneralTab: true,
          sortMenu: <TiebaForumMenuItem>[
            TiebaForumMenuItem(text: '最新回复', value: 0),
            TiebaForumMenuItem(text: '最新发布', value: 1),
          ],
        ),
        TiebaForumTab(
          id: 'good',
          type: 'good',
          name: '精品',
          isGoodTab: true,
          subTabs: <TiebaGoodPostClassify>[
            TiebaGoodPostClassify(classId: '1', className: '公告'),
            TiebaGoodPostClassify(classId: '2', className: '攻略'),
            TiebaGoodPostClassify(classId: '3', className: '晒图'),
          ],
        ),
      ];

  TiebaUserLikeForum _likeForumView(_ForumSeed forum, {String level = '6'}) =>
      TiebaUserLikeForum(
        forumId: forum.fid,
        forumName: forum.name,
        avatar: forum.avatar,
        memberCount: '${forum.member}',
        levelId: level,
      );

  TiebaUserPost _userPostView(_ThreadSeed seed, {bool isThread = true}) {
    final List<TiebaMedia> images = <TiebaMedia>[
      for (final TiebaPostContent content in seed.posts.first.parts)
        if (content is TiebaImageContent && content.originalSrc.isNotEmpty)
          TiebaMedia(
            bigPic: content.displaySrc,
            originPic: content.originalSrc,
          ),
    ];
    return TiebaUserPost(
      threadId: seed.tid,
      userId: seed.author.uid,
      userPortrait: seed.author.avatar,
      username: seed.author.name,
      title: seed.title,
      createTime: _unixAgo(seed.createdAgo),
      forumName: seed.forumName,
      isThread: isThread,
      agreeNum: '${seed.agrees}',
      disagreeNum: '${seed.disagrees}',
      replyNum: '${seed.replies}',
      quotaContent: isThread ? null : '引用自：${seed.title}',
      content: seed.posts.first.parts,
      images: images,
      videoInfo: seed.video,
    );
  }

  TiebaStoredThread _storedThreadView(_ThreadSeed seed) {
    final List<TiebaStoredThreadMedia> media = <TiebaStoredThreadMedia>[
      for (final TiebaPostContent content in seed.posts.first.parts)
        if (content is TiebaImageContent && content.displaySrc.isNotEmpty)
          TiebaStoredThreadMedia(
            type: 'pic',
            bigPic: content.displaySrc,
          )
        else if (content is TiebaVideoContent &&
            (content.cover ?? '').isNotEmpty)
          TiebaStoredThreadMedia(type: 'flash', vpic: content.cover),
    ];
    final int newCount = seed.replies % 4;
    return TiebaStoredThread(
      id: seed.tid,
      pid: _postId(seed, 0),
      isFollowed: true,
      isDeleted: false,
      postNo: '${seed.replies + 1}',
      postNoMsg: '更新到第 ${seed.replies + 1} 楼',
      title: seed.title,
      media: media,
      count: '$newCount',
      portrait: seed.author.avatar,
      uid: seed.author.uid,
      nameShow: seed.author.name,
      username: seed.author.username,
    );
  }

  List<TiebaMessage> _messagesOf(TiebaMessageKind kind, int pn) {
    if (pn > 1) return <TiebaMessage>[];
    final List<_ThreadSeed> pool = _seedThreads;
    final List<TiebaMessage> messages = <TiebaMessage>[];
    for (int i = 0; i < 5; i++) {
      final _ThreadSeed seed = pool[(i * 3 + kind.index) % pool.length];
      final _Persona actor = _personas[(i + kind.index + 2) % _personas.length];
      final String content;
      final String quote;
      final String title;
      switch (kind) {
        case TiebaMessageKind.reply:
          content = <String>[
            '这个我也有同感，最近下班之后完全不想动。',
            '图拍得不错，第二张的光线很好。',
            '请问后来解决了吗？我也遇到了一样的问题。',
            '刚看到，先收藏了，回头慢慢看。',
            '细节补充一下：我这边用的是另一套配置，也能跑。',
          ][i];
          quote = '';
          title = seed.title;
        case TiebaMessageKind.at:
          content = <String>[
            '@$_profileName 你之前说的那家店我去吃了，确实不错。',
            '@$_profileName 这组照片的后期思路能分享一下吗？',
            '@$_profileName 周末有空一起去看展吗？',
            '@$_profileName 上次那个问题后来怎么处理的？',
            '@$_profileName 这个帖子你应该会感兴趣。',
          ][i];
          quote = '';
          title = seed.title;
        case TiebaMessageKind.like:
          content = '觉得你的这条内容挺有帮助的。';
          quote = i.isEven
              ? seed.title
              : seed.posts.first.parts
                  .whereType<TiebaTextContent>()
                  .map((TiebaTextContent c) => c.text)
                  .join(' ')
                  .split('。')
                  .first;
          title = seed.title;
      }
      messages.add(TiebaMessage(
        kind: kind,
        unread: i < (kind == TiebaMessageKind.reply ? 3 : 2),
        likedThread: kind == TiebaMessageKind.like && i.isEven,
        time: DateTime.now().subtract(Duration(hours: i * 3 + kind.index + 1)),
        content: content,
        quoteContent: quote,
        fname: seed.forumName,
        title: title,
        threadId: seed.tid,
        postId: kind == TiebaMessageKind.like ? '' : _postId(seed, i + 1),
        portrait: actor.avatar,
        uid: actor.uid,
        nameShow: actor.name,
        username: actor.username,
      ));
    }
    return messages;
  }

  List<TiebaSearchPost> _searchResults(String keywords, {String? fname}) {
    final String kw = keywords.trim();
    final List<TiebaSearchPost> results = <TiebaSearchPost>[];
    for (final _ThreadSeed seed in _seedThreads) {
      final String firstText = seed.posts.first.parts
          .whereType<TiebaTextContent>()
          .map((TiebaTextContent c) => c.text)
          .join(' ');
      if (kw.isEmpty ||
          seed.title.contains(kw) ||
          firstText.contains(kw) ||
          seed.forumName.contains(kw)) {
        results.add(TiebaSearchPost(
          type: 1,
          tid: seed.tid,
          pid: _postId(seed, 0),
          userAvatar: seed.author.avatar,
          username: seed.author.name,
          title: seed.title,
          forumName: fname ?? seed.forumName,
          time: _unixAgo(seed.createdAgo),
          content: firstText,
        ));
      }
    }
    for (int i = 0; results.length < 8; i++) {
      final _ForumSeed forum = _forums[(i + _stableHash(kw)) % _forums.length];
      final _ThreadSeed seed = _generatedSeed(forum.name, 60 + i);
      final String firstText = seed.posts.first.parts
          .whereType<TiebaTextContent>()
          .map((TiebaTextContent c) => c.text)
          .join(' ');
      results.add(TiebaSearchPost(
        type: i.isEven ? 1 : 2,
        tid: seed.tid,
        pid: _postId(seed, i.isEven ? 0 : 1),
        userAvatar: seed.author.avatar,
        username: seed.author.name,
        title: i.isEven ? seed.title : '回复：${seed.title}',
        forumName: fname ?? seed.forumName,
        time: _unixAgo(seed.createdAgo),
        content:
            i.isEven ? firstText : _fillerReplies[i % _fillerReplies.length],
      ));
    }
    return results;
  }

  List<_ThreadSeed> _topicSeeds(String name) {
    return _topicThreadCache.putIfAbsent(name, () {
      final String fid = _topicMeta[name]?.fid ?? '5';
      final String forumName = _topicMeta[name]?.forumName ?? '抗压背锅';
      final List<String> titles = <String>[
        '$name：大家觉得这次主要问题出在哪？',
        '$name 之后，队伍需要补强哪个位置',
        '理性讨论：$name 这场的几个关键节点',
        '看了三遍回放，$name 其实没有那么糟',
        '关于 $name，我有一点不同的看法',
        '$name 数据整理（截至今天）',
        '如果只能改一个地方，$name 应该先动哪里',
        '$name 相关，想听听大家怎么看',
      ];
      final List<_ThreadSeed> seeds = <_ThreadSeed>[];
      for (int i = 0; i < titles.length; i++) {
        final _Persona author = _personas[(i + 2) % _personas.length];
        final String tid = _stableTid('topic|$name|$i');
        final _ThreadSeed seed = _ThreadSeed(
          tid: tid,
          fid: fid,
          forumName: forumName,
          title: titles[i],
          author: author,
          createdAgo: Duration(hours: i * 2 + 1),
          lastReplyAgo: Duration(minutes: i * 7 + 3),
          views: 2400 + i * 1730,
          replies: 18 + i * 11,
          agrees: 40 + i * 27,
          disagrees: i % 4,
          posts: <_PostSeed>[
            _post(
              author,
              <TiebaPostContent>[
                _text(
                  '主要是想听听不同意见，先把几个关键时间点列一下。\n'
                  '如果只看结果很容易下结论，但过程里其实还有不少细节。',
                ),
              ],
              subs: <_SubSeed>[
                _SubSeed(
                  _personas[(i + 7) % _personas.length],
                  _fillerSubReplies[i % _fillerSubReplies.length],
                  agree: i * 2,
                ),
              ],
              agree: 40 + i * 27,
              ip: _ipLocations[i % _ipLocations.length],
            ),
            _post(
              _personas[(i + 5) % _personas.length],
              <TiebaPostContent>[
                _text(_fillerReplies[(i * 4) % _fillerReplies.length]),
              ],
              agree: 12 + i * 3,
              ip: _ipLocations[(i + 2) % _ipLocations.length],
            ),
          ],
        );
        _catalog[tid] = seed;
        seeds.add(seed);
      }
      return seeds;
    });
  }

  Future<void> _wait() => latency == Duration.zero
      ? Future<void>.value()
      : Future<void>.delayed(latency);

  NetAPIError _error(String message) => NetAPIError(
        type: NetAPIErrorType.actionFalied,
        redoTimes: 0,
        errorMessage: message,
      );

  void _requireLogin() {
    if (!loggedIn) throw _error('请先登录');
  }

  // ── 登录态 ──────────────────────────────────────────────────────────────

  @override
  bool get isLogin => loggedIn;

  @override
  Future<void> init() async => _wait();

  @override
  Future<bool> checkLogin() async {
    await _wait();
    return loggedIn;
  }

  @override
  void logout() {
    loggedIn = false;
    _host?.deviceIdStore.setString('demo.loggedOut', '1');
  }

  @override
  Future<bool> applyWebviewLogin(Map<String, String> hostCookies) async {
    await _wait();
    loggedIn = true;
    _host?.deviceIdStore.setString('demo.loggedOut', '0');
    return true;
  }

  @override
  Future<MyUserData> getMyInfo() async {
    await _wait();
    _requireLogin();
    return MyUserData(
      id: int.parse(_me.uid),
      uid: int.parse(_me.uid),
      name: _me.username,
      nameShow: _profileName,
      isLogin: true,
      isVerify: false,
      portrait: _profileAvatar,
      portraitUrl: _profileAvatar,
      likeForumNum: _likes.length,
      postNum: 128,
      concernNum: 186,
      fansNum: 624,
      intro: _profileIntro,
      userSex: int.tryParse(_profileSex),
    );
  }

  @override
  Future<TiebaProfileUpdateResult> updateUserProfile({
    String? nickname,
    String? intro,
    String? sex,
  }) async {
    await _wait();
    _requireLogin();
    if (nickname != null && nickname.trim().isNotEmpty) {
      _profileName = nickname.trim();
    }
    if (intro != null) {
      _profileIntro = intro;
    }
    if (sex != null && (sex == '1' || sex == '2')) {
      _profileSex = sex;
    }
    return const TiebaProfileUpdateResult(message: '资料已保存');
  }

  @override
  Future<TiebaAvatarUpdateResult> updateAvatar(UploadFile image) async {
    await _wait();
    _requireLogin();
    _profileAvatar =
        _demoAvatars[_stableHash(image.resourceId) % _demoAvatars.length];
    return TiebaAvatarUpdateResult(
      portraitUrl: _profileAvatar,
      message: '头像已更新',
    );
  }

  // ── 读取 ────────────────────────────────────────────────────────────────

  @override
  Future<TiebaThreadPage> getThreadPage(
    String kz, {
    String? pid,
    int pn = 1,
    int rn = 30,
    bool onlyLz = false,
  }) async {
    await _wait();
    final _ThreadSeed seed = _seedFor(kz);
    final List<_PostSeed> all = _postsFor(seed);
    final List<MapEntry<int, _PostSeed>> indexed = <MapEntry<int, _PostSeed>>[
      for (int i = 0; i < all.length; i++) MapEntry<int, _PostSeed>(i, all[i]),
    ];
    final List<MapEntry<int, _PostSeed>> selected = onlyLz
        ? indexed
            .where((MapEntry<int, _PostSeed> entry) =>
                entry.value.author.uid == seed.author.uid)
            .toList()
        : indexed;
    final int pageSize = rn < 1 ? 30 : rn;
    int page = pn < 1 ? 1 : pn;
    if (pid != null && pid.isNotEmpty) {
      final int at = selected.indexWhere(
          (MapEntry<int, _PostSeed> entry) => _postId(seed, entry.key) == pid);
      if (at >= 0) page = at ~/ pageSize + 1;
    }
    final int start = (page - 1) * pageSize;
    final int end = math.min(start + pageSize, selected.length);
    final int totalPage =
        selected.isEmpty ? 1 : (selected.length - 1) ~/ pageSize + 1;
    final List<TiebaThreadPagePost> posts = <TiebaThreadPagePost>[
      for (final MapEntry<int, _PostSeed> entry
          in selected.sublist(math.min(start, selected.length), end))
        _buildPost(seed, entry.key, entry.value),
    ];
    final Map<String, TiebaAuthor> authors = <String, TiebaAuthor>{
      seed.author.uid: seed.author.author(),
    };
    for (final TiebaThreadPagePost post in posts) {
      authors[post.uid] = _personaByUid(post.uid).author();
      for (final TiebaSubPost sub in post.subPostList) {
        authors[sub.uid] = _personaByUid(sub.uid).author();
      }
    }
    return TiebaThreadPage(
      posts: posts,
      page: TiebaPageInfo(
        currentPage: page,
        totalPage: totalPage,
        hasMore: end < selected.length,
        hasPrev: page > 1,
      ),
      thread: TiebaThreadData(
        agreeType: '0',
        authorUid: seed.author.uid,
        poll: seed.poll == null ? null : _pollOf(seed),
        hasPoll: seed.poll != null,
      ),
      userListSet: authors,
      videoInfo: seed.video,
      isStored: _storedTids.contains(seed.tid),
      tid: seed.tid,
      title: seed.title,
      fid: seed.fid,
      forumName: seed.forumName,
      avatar: _ensureForum(seed.forumName).avatar,
      topPn: page,
      bottomPn: page,
      hasMore: end < selected.length,
      hasPrev: page > 1,
      onlyLz: onlyLz,
    );
  }

  @override
  Future<ForumPage> getForumPage({
    required String kw,
    required int pn,
    int rn = 20,
    int sortType = 0,
    bool isgood = false,
    int cid = 0,
    TiebaForumTab? tab,
    int partitionType = 0,
    String frsCommonInfo = '',
    String topCardId = '',
  }) async {
    await _wait();
    final String keyword = _normalizeForum(kw);
    final _ForumSeed forum = _ensureForum(keyword);
    final List<_ThreadSeed> all =
        _ensureForumThreads(keyword, good: isgood || (tab?.isGoodTab ?? false));
    final List<_ThreadSeed> ordered = List<_ThreadSeed>.of(all);
    if (sortType == 1) {
      ordered.sort((_ThreadSeed a, _ThreadSeed b) {
        if (a.isTop != b.isTop) {
          return a.isTop ? -1 : 1;
        }
        return a.createdAgo.compareTo(b.createdAgo);
      });
    }
    final int page = pn < 1 ? 1 : pn;
    final int pageSize = rn < 1 ? 20 : rn;
    final int start = (page - 1) * pageSize;
    final int end = math.min(start + pageSize, ordered.length);
    final int totalPage =
        ordered.isEmpty ? 1 : (ordered.length - 1) ~/ pageSize + 1;
    return ForumPage(
      threads: <TiebaThreadInfo>[
        for (final _ThreadSeed seed
            in ordered.sublist(math.min(start, ordered.length), end))
          _threadInfo(seed),
      ],
      forum: _forumHeader(forum),
      page: TiebaPageInfo(
        currentPage: page,
        totalPage: totalPage,
        hasMore: end < ordered.length,
        hasPrev: page > 1,
      ),
      tabs: _forumTabs(),
      defaultTabId: 'main',
      isCardFeed: keyword == '图片',
      frsCommonInfo: 'demo-frs-$keyword',
      topCardId: '',
    );
  }

  @override
  Future<RecommendPage> getRecommThread(int pageThreadCount, int pn) async {
    await _wait();
    final List<_ThreadSeed> pool = _recommendPool();
    final int pageSize = pageThreadCount < 1 ? 15 : pageThreadCount;
    final int page = pn < 1 ? 1 : pn;
    final int start = (page - 1) * pageSize;
    final int end = math.min(start + pageSize, pool.length);
    if (start >= pool.length) return const RecommendPage(threads: []);
    final List<_ThreadSeed> slice =
        pool.sublist(math.min(start, pool.length), end);
    return RecommendPage(
      threads: <TiebaThreadInfo>[
        for (int i = 0; i < slice.length; i++)
          (start + i) % 5 == 1 && slice[i].posts.length > 1
              ? _replyThreadInfo(slice[i], 1)
              : _threadInfo(slice[i]),
      ],
    );
  }

  @override
  Future<InnerFloor> getInnerFloor(
    String kz,
    String pid, {
    String spid = "",
    int pn = 1,
    int rn = 20,
  }) async {
    await _wait();
    final _ThreadSeed seed = _seedFor(kz);
    final List<_PostSeed> all = _postsFor(seed);
    int index = -1;
    for (int i = 0; i < all.length; i++) {
      if (_postId(seed, i) == pid) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      index = 0;
    }
    final int safeIndex = index.clamp(0, all.length - 1);
    final _PostSeed parent = all[safeIndex];
    final TiebaThreadPagePost post = _buildPost(seed, safeIndex, parent);
    final Map<String, TiebaAuthor> authors = <String, TiebaAuthor>{
      parent.author.uid: parent.author.author(),
    };
    for (final TiebaSubPost sub in post.subPostList) {
      authors[sub.uid] = _personaByUid(sub.uid).author();
    }
    return InnerFloor(
      post: post,
      subposts: post.subPostList,
      page: TiebaPageInfo(
          currentPage: pn, totalPage: 1, hasMore: false, hasPrev: false),
      thread: TiebaThreadData(
        agreeType: '0',
        authorUid: seed.author.uid,
        poll: seed.poll == null ? null : _pollOf(seed),
        hasPoll: seed.poll != null,
      ),
      authors: authors,
    );
  }

  @override
  Future<TiebaUserProfile> getUserInfo({
    required String uid,
    int pn = 1,
  }) async {
    await _wait();
    final _Persona persona = _personaByUid(uid);
    final int salt = _stableHash(uid);
    final bool self = uid == _me.uid;
    final List<TiebaUserLikeForum> forums = self
        ? <TiebaUserLikeForum>[
            for (final LikeForumInfo info in _likes.values.take(6))
              _likeForumView(
                _ensureForum(info.forumName),
                level: info.levelId,
              ),
          ]
        : <TiebaUserLikeForum>[
            for (final _ForumSeed forum in _forums.take(4))
              _likeForumView(forum, level: '${forum.level}'),
          ];
    return TiebaUserProfile(
      uid: uid,
      nameShow: persona.name,
      username: persona.username,
      nicknameEditing: false,
      editingNickname: '',
      portraitUrl: persona.avatar,
      intro: persona.intro,
      sex: '${persona.sex}',
      tbAge: '${3 + salt % 12}.${salt % 10}年',
      concernNum: '${60 + salt % 220}',
      fansNum: '${120 + salt % 1800}',
      likeForumNum: '${self ? _likes.length : 4 + salt % 20}',
      postNum: '${self ? 128 : 30 + salt % 400}',
      rePostNum: '${self ? 860 : 200 + salt % 3200}',
      totalAgreeNum: '${self ? 12480 : 800 + salt % 30000}',
      likeForums: forums,
    );
  }

  @override
  Future<TiebaUserPostPage> getUserPost({
    required String uid,
    int pn = 1,
    int rn = 20,
  }) async {
    await _wait();
    final List<_ThreadSeed> seeds = <_ThreadSeed>[
      for (final _ThreadSeed seed in _seedThreads)
        if (seed.author.uid == uid) seed,
    ];
    for (int i = seeds.length; i < 8; i++) {
      final _ForumSeed forum = _forums[(i + _stableHash(uid)) % _forums.length];
      final _ThreadSeed generated = _generatedSeed(forum.name, 140 + i);
      if (generated.author.uid != uid) {
        seeds.add(_ThreadSeed(
          tid: generated.tid,
          fid: generated.fid,
          forumName: generated.forumName,
          title: generated.title,
          author: _personaByUid(uid),
          createdAgo: generated.createdAgo,
          lastReplyAgo: generated.lastReplyAgo,
          views: generated.views,
          replies: generated.replies,
          agrees: generated.agrees,
          disagrees: generated.disagrees,
          posts: generated.posts,
        ));
      } else {
        seeds.add(generated);
      }
    }
    return TiebaUserPostPage(
      hidePost: false,
      posts: <TiebaUserPost>[
        for (final _ThreadSeed seed in seeds)
          _userPostView(seed, isThread: true),
      ],
    );
  }

  @override
  Future<TiebaUserPostPage> getUserPostLowVersion({
    required String uid,
    int pn = 1,
    int rn = 20,
  }) async {
    await _wait();
    final _Persona persona = _personaByUid(uid);
    return TiebaUserPostPage(
      hidePost: false,
      posts: <TiebaUserPost>[
        for (int i = 0; i < 6; i++)
          TiebaUserPost(
            threadId: _seedThreads[(i * 3) % _seedThreads.length].tid,
            userId: uid,
            userPortrait: persona.avatar,
            username: persona.name,
            title: _seedThreads[(i * 3) % _seedThreads.length].title,
            createTime: _unixAgo(Duration(hours: i * 7 + 1)),
            forumName: _seedThreads[(i * 3) % _seedThreads.length].forumName,
            isThread: false,
            agreeNum: '${i * 3}',
            disagreeNum: '0',
            replyNum: '0',
            quotaContent: _seedThreads[(i * 3) % _seedThreads.length].title,
            content: <TiebaPostContent>[
              _text(_fillerReplies[(i * 4) % _fillerReplies.length]),
            ],
            images: const <TiebaMedia>[],
            videoInfo: null,
          ),
      ],
    );
  }

  @override
  Future<UserForumLikePage> getUserForumnLike(
    String uid,
    String myUid,
    int pn,
    int pageSize,
  ) async {
    await _wait();
    if (uid == _me.uid || uid == myUid) {
      return UserForumLikePage(
        forums: <TiebaUserLikeForum>[
          for (final LikeForumInfo info in _likes.values)
            _likeForumView(
              _ensureForum(info.forumName),
              level: info.levelId,
            ),
        ],
      );
    }
    return UserForumLikePage(
      forums: <TiebaUserLikeForum>[
        for (final _ForumSeed forum in _forums.take(6))
          _likeForumView(forum, level: '${forum.level}'),
      ],
    );
  }

  @override
  Future<MessagePage> getReply(int pn) async {
    await _wait();
    return MessagePage(
      items: _messagesOf(TiebaMessageKind.reply, pn),
      hasMore: false,
      unread: 3,
    );
  }

  @override
  Future<MessagePage> getAtMe(int pn) async {
    await _wait();
    return MessagePage(
      items: _messagesOf(TiebaMessageKind.at, pn),
      hasMore: false,
      unread: 1,
    );
  }

  @override
  Future<MessagePage> getLike(int pn) async {
    await _wait();
    return MessagePage(
      items: _messagesOf(TiebaMessageKind.like, pn),
      hasMore: false,
      unread: 2,
    );
  }

  @override
  Future<MessageUnreadCounts> getMessageUnread() async =>
      const MessageUnreadCounts(reply: 3, at: 1, like: 2);

  @override
  Future<SearchForumResult> searchForum(String keywords, int pn,
      {int rn = 10}) async {
    await _wait();
    final String kw = keywords.trim();
    final List<TiebaSearchForum> forums = <TiebaSearchForum>[
      for (final _ForumSeed forum in _forums)
        if (kw.isEmpty || forum.name.contains(kw) || forum.brief.contains(kw))
          TiebaSearchForum(
            name: forum.name,
            img: forum.avatar,
            brief: forum.brief,
            member: forum.member,
            post: forum.post,
            isLike: _likes.containsKey(forum.fid),
          ),
    ];
    if (forums.isEmpty && kw.isNotEmpty) {
      final _ForumSeed generated = _ensureForum(kw);
      forums.add(TiebaSearchForum(
        name: generated.name,
        img: generated.avatar,
        brief: generated.brief,
        member: generated.member,
        post: generated.post,
        isLike: false,
      ));
    }
    return SearchForumResult(forums: forums);
  }

  @override
  Future<SearchMixedPage> searchMixed(String keywords,
      {int pn = 1, int rn = 20}) async {
    await _wait();
    final List<TiebaSearchPost> posts = _searchResults(keywords);
    final String kw = keywords.trim();
    _ForumSeed? forum;
    for (final _ForumSeed candidate in _forums) {
      if (candidate.name.contains(kw) || kw.contains(candidate.name)) {
        forum = candidate;
        break;
      }
    }
    return SearchMixedPage(
      cards: <SearchMixedCard>[
        if (forum != null)
          SearchMixedCard.forum(TiebaSearchForum(
            name: forum.name,
            img: forum.avatar,
            brief: forum.brief,
            member: forum.member,
            post: forum.post,
            isLike: _likes.containsKey(forum.fid),
          )),
        for (final TiebaSearchPost post in posts.take(6))
          SearchMixedCard.thread(post),
      ],
      hasMore: false,
    );
  }

  @override
  Future<SearchPostPage> searchPost(
    String keywords, {
    int pn = 1,
    int order = 0,
    int filter = 1,
    int ct = 2,
    String? fname,
  }) async {
    await _wait();
    final List<TiebaSearchPost> all = _searchResults(keywords, fname: fname);
    final int start = ((pn < 1 ? 1 : pn) - 1) * 20;
    final int end = math.min(start + 20, all.length);
    return SearchPostPage(
      posts: start >= all.length
          ? const <TiebaSearchPost>[]
          : all.sublist(start, end),
      hasMore: end < all.length,
    );
  }

  @override
  Future<SearchUserResult> searchUser(String keyword) async {
    await _wait();
    final String kw = keyword.trim();
    final List<TiebaUserMatch> users = <TiebaUserMatch>[
      for (final _Persona persona in <_Persona>[_me, ..._personas])
        if (kw.isEmpty ||
            persona.name.contains(kw) ||
            persona.username.contains(kw) ||
            persona.intro.contains(kw))
          TiebaUserMatch(
            id: persona.uid,
            name: persona.username,
            userNickname: persona.name,
            showNickname: persona.name,
            portrait: persona.avatar,
            intro: persona.intro,
          ),
    ];
    return SearchUserResult(users: users.take(12).toList());
  }

  @override
  Future<ThreadStorePage> getThreadStore(int offset, String myUid,
      {int rn = 20}) async {
    await _wait();
    final List<TiebaStoredThread> threads = <TiebaStoredThread>[
      for (final String tid in _storedTids)
        if (_catalog[tid] != null) _storedThreadView(_catalog[tid]!),
    ];
    return ThreadStorePage(threads: threads);
  }

  @override
  Future<List<LikeForumInfo>> getLikes() async {
    await _wait();
    return _likes.values.toList(growable: false);
  }

  @override
  Future<void> refreshLikes() async => _wait();

  @override
  int? get cachedUid => loggedIn ? int.parse(_me.uid) : null;

  @override
  Future<int?> getUID() async {
    await _wait();
    return loggedIn ? int.parse(_me.uid) : null;
  }

  @override
  Future<TiebaTopicDetail> getTopicDetail({
    required String name,
    String topicId = '',
    String fid = '',
    String forumName = '',
  }) async {
    await _wait();
    final String id = topicId.isNotEmpty
        ? topicId
        : 'topic_${_stableTid(name).substring(0, 8)}';
    final TiebaTopicDetail detail = TiebaTopicDetail(
      id: id,
      name: name,
      desc: '这里汇总了吧友关于「$name」的讨论：比赛复盘、数据整理和一些不太成熟的想法都在里面，'
          '欢迎补充自己的视角。',
      cover: '',
      postNum: '${1200 + _stableHash(name) % 6000}',
      discussNum: '${180 + _stableHash(name) % 1200}',
      hotValue: '${80 + _stableHash(name) % 900}',
      fid: fid.isNotEmpty ? fid : '5',
      forumName: forumName.isNotEmpty ? _normalizeForum(forumName) : '抗压背锅',
      createTime: _unixAgo(const Duration(days: 3)),
      shareTitle: '#$name#',
    );
    _topicMeta[name] = detail;
    return detail;
  }

  @override
  Future<TiebaTopicThreadPage> getTopicThreads({
    required String name,
    String topicId = '',
    int page = 1,
    int sort = 1,
    String lastId = '',
  }) async {
    await _wait();
    final List<_ThreadSeed> all = _topicSeeds(name);
    final List<_ThreadSeed> ordered = sort == 2 ? all.reversed.toList() : all;
    final int current = page < 1 ? 1 : page;
    final int start = (current - 1) * 6;
    final int end = math.min(start + 6, ordered.length);
    return TiebaTopicThreadPage(
      threads: start >= ordered.length
          ? const <TiebaThreadInfo>[]
          : <TiebaThreadInfo>[
              for (final _ThreadSeed seed
                  in ordered.sublist(start, math.min(end, ordered.length)))
                _threadInfo(seed),
            ],
      hasMore: end < ordered.length,
      lastId: '',
      currentPage: current,
    );
  }

  // ── 写入 ────────────────────────────────────────────────────────────────

  @override
  Future<void> agreePost(
    String postID,
    String threadID,
    int objType, {
    String? forumId,
    int agreeType = 2,
    int opType = 0,
  }) async {
    await _wait();
    _requireLogin();
    if (opType == 1) {
      _likedPosts.remove(postID);
      _dislikedPosts.remove(postID);
      return;
    }
    if (agreeType == 5) {
      _likedPosts.remove(postID);
      _dislikedPosts.add(postID);
    } else {
      _dislikedPosts.remove(postID);
      _likedPosts.add(postID);
    }
  }

  @override
  Future<void> voteThreadPoll(
    String threadID,
    String forumId,
    Set<int> optionIds,
  ) async {
    await _wait();
    _requireLogin();
    final _ThreadSeed? seed = _catalog[threadID];
    if (seed?.poll == null) {
      throw _error('这个帖子没有投票');
    }
    final Set<int> selected =
        _pollSelections.putIfAbsent(threadID, () => <int>{});
    final bool multiple = seed!.poll!.multiple;
    if (!multiple) selected.clear();
    for (final int id in optionIds) {
      if (!selected.add(id)) continue;
      for (final _PollOptionSeed option in seed.poll!.options) {
        if (option.id == id) {
          option.votes += 1;
          seed.poll!.participants += 1;
        }
      }
    }
    _host?.onMessage?.call('投票成功');
  }

  @override
  Future<TiebaPublishResult> publishThread({
    required String fid,
    required String forumName,
    required String title,
    required String content,
    int imageCount = 0,
    TiebaPublishPoll? poll,
    String? topicId,
    bool? hideFromProfile,
    String? contentStatement,
    TiebaPublishScore? score,
  }) async {
    await _wait();
    _requireLogin();
    final String forum = _normalizeForum(forumName);
    final String tid = _stableTid(
        'publish|$forum|$title|${DateTime.now().microsecondsSinceEpoch}');
    final List<TiebaPostContent> parts = <TiebaPostContent>[
      TiebaTextContent(text: content, uid: _me.uid),
      if (topicId != null && topicId.isNotEmpty) _topic(topicId),
    ];
    final _ThreadSeed seed = _ThreadSeed(
      tid: tid,
      fid: fid,
      forumName: forum,
      title: title,
      author: _me,
      createdAgo: Duration.zero,
      lastReplyAgo: Duration.zero,
      views: 0,
      replies: 0,
      agrees: 0,
      disagrees: 0,
      posts: <_PostSeed>[
        _post(_me, parts, ip: '广东'),
      ],
      poll: poll == null
          ? null
          : _PollSeed(
              poll.title,
              <_PollOptionSeed>[
                for (int i = 0; i < poll.options.length; i++)
                  _PollOptionSeed(i + 1, poll.options[i], 0),
              ],
              multiple: poll.multiple,
            ),
    );
    _catalog[tid] = seed;
    _forumThreadCache.remove('$forum|false');
    _forumThreadCache.remove('$forum|true');
    return TiebaPublishResult(tid: tid, message: '发布成功');
  }

  @override
  Future<TiebaPublisherConfig> getPublisherConfig({required String fid}) async {
    await _wait();
    return const TiebaPublisherConfig(
      statements: <String>['本贴为原创内容', '本贴含 AI 生成内容'],
      scoreEnabled: true,
    );
  }

  @override
  Future<List<TiebaComposeTopic>> searchComposeTopics({
    required String fid,
    String prefix = '',
  }) async {
    await _wait();
    final List<TiebaComposeTopic> topics = <TiebaComposeTopic>[
      const TiebaComposeTopic(id: '1001', name: '周末去哪儿'),
      const TiebaComposeTopic(id: '1002', name: '今日份随手拍'),
      const TiebaComposeTopic(id: '1003', name: '我的桌面'),
      const TiebaComposeTopic(id: '1004', name: '深夜碎碎念'),
      const TiebaComposeTopic(id: '1005', name: '最近在玩什么'),
    ];
    return prefix.isEmpty
        ? topics
        : topics
            .where((TiebaComposeTopic topic) => topic.name.contains(prefix))
            .toList();
  }

  @override
  Future<String> replyThread(
    String content,
    String kw,
    String fid,
    String tid, {
    List<String>? photos,
  }) async {
    await _wait();
    _requireLogin();
    final _ThreadSeed? seed = _catalog[tid];
    if (seed != null) {
      seed.replies += 1;
      seed.posts.add(_post(
        _me,
        <TiebaPostContent>[
          TiebaTextContent(text: content, uid: _me.uid),
          for (final String photo in photos ?? const <String>[])
            if (photo.isNotEmpty) _image(photo),
        ],
        ip: '广东',
      ));
    }
    _host?.onMessage?.call('回复成功');
    return '回复成功';
  }

  @override
  Future<String> replyFloor(
    String content,
    String kw,
    String fid,
    String tid,
    String floorId, {
    List<String>? photos,
    String replyUID = "",
  }) async {
    await _wait();
    _requireLogin();
    _host?.onMessage?.call('回复成功');
    return '回复成功';
  }

  @override
  Future<void> favoForum(String fid, String forumName) async {
    await _wait();
    _requireLogin();
    final String name = _normalizeForum(forumName);
    final _ForumSeed forum = _ensureForum(name);
    _likes[fid] = LikeForumInfo(
      forumId: fid,
      forumName: name,
      avatar: forum.avatar,
      levelId: '1',
      isSign: '0',
    );
  }

  @override
  Future<void> unfavoForum({
    required String fid,
    required String forumName,
  }) async {
    await _wait();
    _requireLogin();
    _likes.remove(fid);
  }

  @override
  Future<void> threadAddStore(String tid, String pid, {int status = 1}) async {
    await _wait();
    _requireLogin();
    if (status == 1) {
      _storedTids.add(tid);
    } else {
      _storedTids.remove(tid);
    }
  }

  @override
  Future<void> threadRemoveStore(String tid) async {
    await _wait();
    _requireLogin();
    _storedTids.remove(tid);
  }

  @override
  Future<void> signAll() async {
    await _wait();
    _requireLogin();
    final List<LikeForumInfo> all = _likes.values.toList(growable: false);
    for (int i = 0; i < all.length; i++) {
      final LikeForumInfo forum = all[i];
      _host?.onSignProgress
          ?.call(i + 1, all.length, '正在签到', '${forum.forumName}吧');
      _likes[forum.forumId] = LikeForumInfo(
        forumId: forum.forumId,
        forumName: forum.forumName,
        avatar: forum.avatar,
        levelId: forum.levelId,
        isSign: '1',
      );
      _host?.onForumSigned?.call(forum.forumName, true);
    }
    _host?.onSignProgressDone?.call();
    _host?.onMessage?.call('签到完成，共 ${all.length} 个吧');
  }

  @override
  Future<SignResult> signOneForum(String kw, {String? fid}) async {
    await _wait();
    _requireLogin();
    final String name = _normalizeForum(kw);
    bool already = false;
    for (final MapEntry<String, LikeForumInfo> entry in _likes.entries) {
      if (entry.value.forumName == name) {
        already = entry.value.isSign == '1';
        _likes[entry.key] = LikeForumInfo(
          forumId: entry.value.forumId,
          forumName: entry.value.forumName,
          avatar: entry.value.avatar,
          levelId: entry.value.levelId,
          isSign: '1',
        );
        _host?.onForumSigned?.call(name, true);
      }
    }
    return SignResult(
      ok: true,
      message: already ? '今天已经签到过了' : '签到成功，经验 +8',
      bonusPoint: already ? '0' : '8',
    );
  }

  @override
  Future<TiebaUploadedImage> uploadPicture(
    String forumName,
    bool saveOrigin,
    UploadFile file,
  ) async {
    await _wait();
    _requireLogin();
    return TiebaUploadedImage(
      picId: 'pic_${file.resourceId}',
      width: file.width,
      height: file.height,
    );
  }

  // ── 举报 / 拉黑 ─────────────────────────────────────────────────────────

  @override
  Future<TiebaReportForm> getReportForm(TiebaReportTarget target) async {
    await _wait();
    return TiebaReportForm(
      url: Uri.parse('https://tieba.baidu.com/mo/q/report'),
      objectType: switch (target.kind) {
        TiebaReportKind.user => 5,
        TiebaReportKind.thread => 3,
        _ => 1,
      },
      threadId: target.threadId,
      postId: target.postId,
      portrait: target.portrait,
      scene: 3,
      groups: <TiebaReportGroup>[
        const TiebaReportGroup(
          title: '违规内容',
          reasons: <TiebaReportReason>[
            TiebaReportReason(
              id: 1,
              groupId: 1,
              title: '广告或垃圾信息',
              fields: <TiebaReportField>[
                TiebaReportField(
                  component: 'content-input',
                  title: '补充说明',
                  required: false,
                  tips: <String>['请描述广告内容或引流方式'],
                ),
              ],
            ),
            TiebaReportReason(
              id: 2,
              groupId: 1,
              title: '色情低俗',
              fields: <TiebaReportField>[
                TiebaReportField(
                  component: 'content-input',
                  title: '补充说明',
                  required: false,
                ),
              ],
            ),
            TiebaReportReason(
              id: 3,
              groupId: 1,
              title: '人身攻击或辱骂',
              fields: <TiebaReportField>[
                TiebaReportField(
                  component: 'content-input',
                  title: '补充说明',
                  required: false,
                ),
              ],
            ),
          ],
        ),
        const TiebaReportGroup(
          title: '其他',
          reasons: <TiebaReportReason>[
            TiebaReportReason(
              id: 9,
              groupId: 2,
              title: '其他问题',
              fields: <TiebaReportField>[
                TiebaReportField(
                  component: 'content-input',
                  title: '请描述问题',
                  required: true,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<void> submitReport(
      TiebaReportForm form, TiebaReportInput input) async {
    await _wait();
    _requireLogin();
    _ensureReportRecordsSeeded();
    final String id =
        '902817465192839${(_reportRecordsProcessing.length + 1000).toString().padLeft(4, '0')}';
    final TiebaReportObjectType objectType = switch (form.objectType) {
      1 || 3 when form.threadId.isNotEmpty && form.postId.isEmpty =>
        TiebaReportObjectType.thread,
      5 => TiebaReportObjectType.user,
      _ when form.postId.isNotEmpty => TiebaReportObjectType.reply,
      _ => TiebaReportObjectType.user,
    };
    _reportRecordsProcessing.insert(
      0,
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: id,
          objectType: objectType,
          rawObjectType: objectType.code,
          complaintTime: DateTime.now(),
          complaintReason: input.reason.title,
          complaintResult: 0,
          complaintedUserName: '被举报用户',
          complaintedAvatar: _demoAvatars[0],
          content: <TiebaReportRecordSegment>[
            if (input.detail.trim().isNotEmpty)
              TiebaReportRecordSegment(
                type: TiebaReportSegmentType.text,
                text: input.detail.trim(),
              ),
          ],
          contentPic: input.imageUrls.isNotEmpty ? input.imageUrls.first : '',
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.processing,
          rawStateIconType: 1,
          stateTitle: '举报已受理，正在核实中',
          stateDesc: '我们已收到你的举报反馈，审核团队将在核实相关内容后在此更新处理结果，请耐心等待。',
          complaintId: id,
          objectType: objectType,
          rawObjectType: objectType.code,
          objectTypeText: objectType.label,
          complaintTime: DateTime.now(),
          complaintReason: input.reason.title,
          complaintedUserName: '被举报用户',
          content: <TiebaReportRecordSegment>[
            if (input.detail.trim().isNotEmpty)
              TiebaReportRecordSegment(
                type: TiebaReportSegmentType.text,
                text: input.detail.trim(),
              ),
          ],
        ),
      ),
    );
    _host?.onMessage?.call('举报已提交，我们会尽快处理');
  }

  @override
  Future<List<TiebaReportThread>> getReportThreads(String portrait) async {
    await _wait();
    return <TiebaReportThread>[
      for (final _ThreadSeed seed in _seedThreads
          .where((_ThreadSeed seed) => seed.author.avatar == portrait)
          .take(5))
        TiebaReportThread(id: seed.tid, title: seed.title),
    ];
  }

  @override
  Future<TiebaBlockSettings> getBlockSettings(String uid) async {
    await _wait();
    return const TiebaBlockSettings(
      extended: false,
      follow: true,
      interact: false,
      chat: true,
    );
  }

  @override
  Future<void> setBlockSettings(String uid, TiebaBlockSettings settings) async {
    await _wait();
    _requireLogin();
    _host?.onMessage?.call('设置已保存');
  }

  // ── 举报记录与处理进度 ──────────────────────────────────────────────────

  bool _reportRecordsSeeded = false;
  final List<_DemoReportEntry> _reportRecordsAccepted = <_DemoReportEntry>[];
  final List<_DemoReportEntry> _reportRecordsProcessing = <_DemoReportEntry>[];

  void _ensureReportRecordsSeeded() {
    if (_reportRecordsSeeded) return;
    _reportRecordsSeeded = true;
    final DateTime now = DateTime.now();

    _reportRecordsProcessing.addAll(<_DemoReportEntry>[
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928388904',
          objectType: TiebaReportObjectType.reply,
          rawObjectType: 2,
          complaintTime: now.subtract(const Duration(minutes: 42)),
          complaintReason: '引战挑衅 / 违规外链',
          complaintResult: 0,
          complaintedUserName: _personas[1].name,
          complaintedAvatar: _personas[1].avatar,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '大家别信楼主的，点击我主页链接看真实情况 ',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.image,
              text: '[图片]',
            ),
          ],
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.processing,
          rawStateIconType: 1,
          stateTitle: '举报已受理，正在核实中',
          stateDesc: '我们已收到你的举报反馈，审核团队将在核实相关内容后在此更新处理结果，请耐心等待。',
          complaintId: '9028174651928388904',
          objectType: TiebaReportObjectType.reply,
          rawObjectType: 2,
          objectTypeText: '回复贴',
          complaintTime: now.subtract(const Duration(minutes: 42)),
          complaintReason: '引战挑衅 / 违规外链',
          complaintedUserName: _personas[1].name,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '大家别信楼主的，点击我主页链接看真实情况 ',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.image,
              text: '[图片]',
            ),
          ],
          faq: const TiebaReportFaq(
            title: '审核进度说明',
            list: <TiebaReportFaqItem>[
              TiebaReportFaqItem(
                question: '一般需要多久完成受理？',
                answer: '多数举报会在 24 小时内完成初审；涉及多楼层上下文核查或人工复核时可能略有延长。',
              ),
              TiebaReportFaqItem(
                question: '受理中可以重复提交吗？',
                answer: '同一内容的举报无需重复提交，重复举报不会加快审核队列。',
              ),
            ],
          ),
        ),
      ),
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928387122',
          objectType: TiebaReportObjectType.thread,
          rawObjectType: 1,
          complaintTime: now.subtract(const Duration(hours: 3, minutes: 15)),
          complaintReason: '恶意刷屏灌水',
          complaintResult: 0,
          complaintedUserName: _personas[3].name,
          complaintedAvatar: _personas[3].avatar,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '十五字十五字十五字十五字十五字 ',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.emoticon,
              text: '[滑稽]',
            ),
          ],
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.processing,
          rawStateIconType: 1,
          stateTitle: '举报已受理，排队审核中',
          stateDesc: '系统已记录该主题贴的举报信息，处理完成后将同步至「已受理」列表。',
          complaintId: '9028174651928387122',
          objectType: TiebaReportObjectType.thread,
          rawObjectType: 1,
          objectTypeText: '主题贴',
          complaintTime: now.subtract(const Duration(hours: 3, minutes: 15)),
          complaintReason: '恶意刷屏灌水',
          complaintedUserName: _personas[3].name,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '十五字十五字十五字十五字十五字 ',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.emoticon,
              text: '[滑稽]',
            ),
          ],
        ),
      ),
    ]);

    final List<_DemoReportEntry> baseAccepted = <_DemoReportEntry>[
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928374651',
          objectType: TiebaReportObjectType.thread,
          rawObjectType: 1,
          complaintTime: now.subtract(const Duration(hours: 2)),
          complaintReason: '发布垃圾广告信息',
          complaintResult: 1,
          complaintedUserName: '某号商小助手',
          complaintedAvatar: _personas[0].avatar,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '出各类闲置账号，联系秒发货 ',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.emoticon,
              text: '[滑稽]',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.image,
              text: '[图片]',
            ),
          ],
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.completed,
          rawStateIconType: 2,
          stateTitle: '举报已处理完成',
          stateDesc: '感谢你对社区氛围的维护，我们已核实相关内容并按社区规则完成处理。',
          complaintId: '9028174651928374651',
          objectType: TiebaReportObjectType.thread,
          rawObjectType: 1,
          objectTypeText: '主题贴',
          complaintTime: now.subtract(const Duration(hours: 2)),
          complaintReason: '发布垃圾广告信息',
          complaintedUserName: '某号商小助手',
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '出各类闲置账号，联系秒发货 ',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.emoticon,
              text: '[滑稽]',
            ),
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.image,
              text: '[图片]',
            ),
          ],
          faq: const TiebaReportFaq(
            title: '处理说明与常见问题',
            list: <TiebaReportFaqItem>[
              TiebaReportFaqItem(
                question: '为什么结果页不展示对方的具体处罚天数？',
                answer: '基于社区规则策略，进度页仅反馈审核受理结论，不对外展示被举报账号的具体处罚明细。',
              ),
            ],
          ),
        ),
      ),
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928374108',
          objectType: TiebaReportObjectType.reply,
          rawObjectType: 2,
          complaintTime: now.subtract(const Duration(days: 1, hours: 3)),
          complaintReason: '人身攻击 / 不友善言论',
          complaintResult: 0,
          complaintedUserName: _personas[2].name,
          complaintedAvatar: _personas[2].avatar,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '这楼里回复确实太急了，但按上下文看不算人身攻击吧？',
            ),
          ],
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.completed,
          rawStateIconType: 2,
          stateTitle: '已完成复核，暂未判定违规',
          stateDesc: '经人工结合上下文核查，该内容暂未达到社区违规处置标准，感谢你的关注与反馈。',
          complaintId: '9028174651928374108',
          objectType: TiebaReportObjectType.reply,
          rawObjectType: 2,
          objectTypeText: '回复贴',
          complaintTime: now.subtract(const Duration(days: 1, hours: 3)),
          complaintReason: '人身攻击 / 不友善言论',
          complaintedUserName: _personas[2].name,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '这楼里回复确实太急了，但按上下文看不算人身攻击吧？',
            ),
          ],
        ),
      ),
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928373880',
          objectType: TiebaReportObjectType.user,
          rawObjectType: 3,
          complaintTime: now.subtract(const Duration(days: 3)),
          complaintReason: '头像或昵称含违规引流信息',
          complaintResult: 1,
          complaintedUserName: '低价代充V_9981',
          complaintedAvatar: _personas[4].avatar,
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.completed,
          rawStateIconType: 2,
          stateTitle: '举报已处理完成',
          stateDesc: '已核实该用户资料存在违规信息，并按规范完成处置。',
          complaintId: '9028174651928373880',
          objectType: TiebaReportObjectType.user,
          rawObjectType: 3,
          objectTypeText: '用户',
          complaintTime: now.subtract(const Duration(days: 3)),
          complaintReason: '头像或昵称含违规引流信息',
          complaintedUserName: '低价代充V_9981',
        ),
      ),
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928372194',
          objectType: TiebaReportObjectType.thread,
          rawObjectType: 1,
          complaintTime: now.subtract(const Duration(days: 5)),
          complaintReason: '搬运侵权 / 虚假标题党视频',
          complaintResult: 1,
          complaintedUserName: '剪辑搬运号77',
          complaintedAvatar: _personas[5].avatar,
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '震惊！刚刚发布的绝密消息居然是这个……',
            ),
          ],
          isVideoThread: true,
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.completed,
          rawStateIconType: 2,
          stateTitle: '举报已处理完成',
          stateDesc: '相关视频主题贴已按社区规则核实处置，感谢协助维护吧内秩序。',
          complaintId: '9028174651928372194',
          objectType: TiebaReportObjectType.thread,
          rawObjectType: 1,
          objectTypeText: '主题贴',
          complaintTime: now.subtract(const Duration(days: 5)),
          complaintReason: '搬运侵权 / 虚假标题党视频',
          complaintedUserName: '剪辑搬运号77',
          content: const <TiebaReportRecordSegment>[
            TiebaReportRecordSegment(
              type: TiebaReportSegmentType.text,
              text: '震惊！刚刚发布的绝密消息居然是这个……',
            ),
          ],
        ),
      ),
      _DemoReportEntry(
        record: TiebaReportRecord(
          complaintId: '9028174651928370012',
          objectType: TiebaReportObjectType.groupMessage,
          rawObjectType: 5,
          complaintTime: now.subtract(const Duration(days: 8)),
          complaintReason: '群聊内刷屏骚扰',
          complaintResult: 1,
          complaintedUserName: '群内刷屏机器人',
          complaintedAvatar: _personas[6].avatar,
        ),
        progress: TiebaReportProgress(
          stateIconType: TiebaReportProgressIconType.completed,
          rawStateIconType: 2,
          stateTitle: '举报已处理完成',
          stateDesc: '已针对该群聊消息举报完成核查处理。',
          complaintId: '9028174651928370012',
          objectType: TiebaReportObjectType.groupMessage,
          rawObjectType: 5,
          objectTypeText: '群聊消息',
          complaintTime: now.subtract(const Duration(days: 8)),
          complaintReason: '群聊内刷屏骚扰',
          complaintedUserName: '群内刷屏机器人',
        ),
      ),
    ];

    _reportRecordsAccepted.addAll(baseAccepted);
    for (int i = 0; i < 18; i++) {
      final int seq = 902817465192836000 + (18 - i) * 113;
      final String cid = '$seq';
      final _Persona targetUser = _personas[(i + 2) % _personas.length];
      final TiebaReportObjectType objType = i % 5 == 0
          ? TiebaReportObjectType.userContent
          : (i.isEven
              ? TiebaReportObjectType.thread
              : TiebaReportObjectType.reply);
      final DateTime at = now.subtract(Duration(days: 10 + i * 2));
      final bool ok = i % 3 != 1;
      final String reason = i % 3 == 0
          ? '广告或垃圾信息'
          : (i % 3 == 1 ? '恶意引战 / 刷屏' : '抄袭或搬运未授权内容');
      final List<TiebaReportRecordSegment> segs = objType.showsContentOnProgress
          ? <TiebaReportRecordSegment>[
              TiebaReportRecordSegment(
                type: TiebaReportSegmentType.text,
                text: '历史举报归档样本 #${i + 6}：相关内容摘要片段预览。',
              ),
            ]
          : const <TiebaReportRecordSegment>[];
      _reportRecordsAccepted.add(
        _DemoReportEntry(
          record: TiebaReportRecord(
            complaintId: cid,
            objectType: objType,
            rawObjectType: objType.code,
            complaintTime: at,
            complaintReason: reason,
            complaintResult: ok ? 1 : 0,
            complaintedUserName: targetUser.name,
            complaintedAvatar: targetUser.avatar,
            content: segs,
          ),
          progress: TiebaReportProgress(
            stateIconType: TiebaReportProgressIconType.completed,
            rawStateIconType: 2,
            stateTitle: ok ? '举报已处理完成' : '已完成复核，暂未判定违规',
            stateDesc: ok
                ? '感谢你对社区氛围的维护，我们已核实相关内容并按规则处理。'
                : '经人工结合上下文核查，该内容暂未达到社区违规处置标准。',
            complaintId: cid,
            objectType: objType,
            rawObjectType: objType.code,
            objectTypeText: objType.label,
            complaintTime: at,
            complaintReason: reason,
            complaintedUserName: targetUser.name,
            content: segs,
          ),
        ),
      );
    }
  }

  @override
  Future<TiebaReportRecordPage> getReportRecords({
    required TiebaReportRecordTab tab,
    int pn = 1,
    int rn = 20,
  }) async {
    await _wait();
    if (!loggedIn) {
      return const TiebaReportRecordPage(
        records: <TiebaReportRecord>[],
        total: 0,
        userId: '0',
      );
    }
    _ensureReportRecordsSeeded();
    final List<_DemoReportEntry> pool = tab == TiebaReportRecordTab.accepted
        ? _reportRecordsAccepted
        : _reportRecordsProcessing;
    final int safePn = pn < 1 ? 1 : pn;
    final int safeRn = rn < 1 ? 20 : rn;
    final int start = (safePn - 1) * safeRn;
    if (start >= pool.length) {
      return TiebaReportRecordPage(
        records: const <TiebaReportRecord>[],
        total: pool.length,
        userId: _me.uid,
      );
    }
    final int end = math.min(start + safeRn, pool.length);
    return TiebaReportRecordPage(
      records: <TiebaReportRecord>[
        for (int i = start; i < end; i++) pool[i].record,
      ],
      total: pool.length,
      userId: _me.uid,
    );
  }

  @override
  Future<TiebaReportProgress> getReportProgress(String complaintId) async {
    await _wait();
    _requireLogin();
    _ensureReportRecordsSeeded();
    for (final _DemoReportEntry entry in <_DemoReportEntry>[
      ..._reportRecordsProcessing,
      ..._reportRecordsAccepted,
    ]) {
      if (entry.record.complaintId == complaintId) {
        return entry.progress;
      }
    }
    throw _error('210009 系统错误');
  }

  // ── 私信 ────────────────────────────────────────────────────────────────

  /// 首次访问私信时铺一组可交互的会话与消息。
  void _seedChats() {
    if (_chatSeeded) return;
    _chatSeeded = true;
    final DateTime now = DateTime.now();

    void seed(_Persona peer, int unread, bool muted, List<_ChatSeedLine> lines,
        {bool peerReadMine = false}) {
      final _DemoChatState state = _DemoChatState(
        peer: peer,
        unread: unread,
        muted: muted,
      );
      for (final _ChatSeedLine line in lines) {
        final DateTime time = now.subtract(Duration(minutes: line.minutesAgo));
        if (line.mine) {
          final int mid = ++_chatMid;
          state.messages.add(TiebaChatMessage(
            id: '$mid',
            localId: '${mid * 100}',
            recordId: '${mid * 100}',
            conversationId: peer.uid,
            senderUid: _me.uid,
            content: line.text,
            time: time,
            isRead: false,
          ));
        } else {
          final int mid = ++_chatMid;
          state.messages.add(TiebaChatMessage(
            id: '$mid',
            localId: '${mid * 100}',
            recordId: '${mid * 100}',
            conversationId: peer.uid,
            senderUid: peer.uid,
            content: line.text,
            time: time,
            isRead: unread == 0,
          ));
        }
      }
      if (peerReadMine) {
        for (int i = 0; i < state.messages.length; i++) {
          final TiebaChatMessage message = state.messages[i];
          if (message.senderUid != _me.uid) continue;
          state.peerReadMid = int.tryParse(message.id) ?? state.peerReadMid;
          state.messages[i] = message.copyWith(isRead: true);
        }
      }
      _chatStates[peer.uid] = state;
    }

    seed(
        _nana,
        2,
        false,
        <_ChatSeedLine>[
          const _ChatSeedLine('在吗？', false, 86),
          const _ChatSeedLine('上次你说的那个帖子，我找不到了 #(笑眼)', false, 85),
          const _ChatSeedLine('在的', true, 80),
          const _ChatSeedLine('你说的是哪个吧的？ #(滑稽)', true, 79),
          const _ChatSeedLine('就是那个讲老式相机的，标题好像有「胶片」两个字', false, 14),
          const _ChatSeedLine('刚看完那个帖子，笑死 #(笑眼)', false, 8),
        ],
        peerReadMine: true);
    seed(_lateCat, 2, true, <_ChatSeedLine>[
      const _ChatSeedLine('明天球场见？', false, 42),
      const _ChatSeedLine('我带水，你带球', false, 41),
      const _ChatSeedLine('好，那我先睡了', true, 300),
    ]);
    seed(_oldRadio, 0, false, <_ChatSeedLine>[
      const _ChatSeedLine('那本书我找到了，回头带给你', false, 1440),
      const _ChatSeedLine('好呀，不急', true, 1435),
    ]);
    seed(_southWind, 0, false, <_ChatSeedLine>[
      const _ChatSeedLine('好久不见，最近怎么样？', false, 2880),
    ]);
    seed(_pencilBox, 0, false, <_ChatSeedLine>[
      const _ChatSeedLine('收到，谢谢！ #(呵呵)', false, 4320),
    ]);
    // 对方已经读过的己方消息：列表里显示「已读」。
    seed(
        _fries,
        0,
        false,
        <_ChatSeedLine>[
          const _ChatSeedLine('那家店我去了，确实不错', true, 2880),
        ],
        peerReadMine: true);
  }

  _DemoChatState _ensureChat(String uid) {
    _seedChats();
    final _DemoChatState? cached = _chatStates[uid];
    if (cached != null) return cached;
    final _DemoChatState created = _DemoChatState(peer: _personaByUid(uid));
    _chatStates[uid] = created;
    return created;
  }

  TiebaConversation _conversationView(_DemoChatState state) {
    final TiebaChatMessage? last =
        state.messages.isEmpty ? null : state.messages.last;
    final bool lastIsMine = last?.senderUid == _me.uid;
    return TiebaConversation(
      id: state.peer.uid,
      peerUid: state.peer.uid,
      title: state.peer.name,
      avatar: state.peer.avatar,
      groupType: 6,
      lastMessage: last?.content ?? '',
      lastMessageIsMine: lastIsMine,
      lastMessageRead: last == null ? true : (lastIsMine ? last.isRead : true),
      lastMessageType: last?.type ?? 1,
      lastTime: last?.time,
      unread: state.unread,
      isMuted: state.muted,
      isBlocked: state.blocked,
    );
  }

  @override
  Future<List<TiebaConversation>> getConversations() async {
    await _wait();
    _requireLogin();
    _seedChats();
    final List<_DemoChatState> states = _chatStates.values
        .where((_DemoChatState state) => state.messages.isNotEmpty)
        .toList();
    states.sort((_DemoChatState a, _DemoChatState b) {
      final DateTime at = a.messages.isEmpty
          ? DateTime.fromMillisecondsSinceEpoch(0)
          : a.messages.last.time;
      final DateTime bt = b.messages.isEmpty
          ? DateTime.fromMillisecondsSinceEpoch(0)
          : b.messages.last.time;
      return bt.compareTo(at);
    });
    return <TiebaConversation>[
      for (final _DemoChatState state in states) _conversationView(state),
    ];
  }

  @override
  Future<ChatMessagePage> getChatMessages(
    String conversationId, {
    ChatCursor? cursor,
    int limit = 30,
  }) async {
    await _wait();
    _requireLogin();
    final _DemoChatState state = _ensureChat(conversationId);
    final List<TiebaChatMessage> all = state.messages;
    int end = all.length;
    if (cursor != null && !cursor.isEmpty) {
      final int index = all.indexWhere((TiebaChatMessage message) =>
          message.id == cursor.beforeId || message.localId == cursor.beforeId);
      end = index < 0 ? 0 : index;
    }
    final int size = limit <= 0 ? 30 : limit;
    final int start = end - size < 0 ? 0 : end - size;
    final List<TiebaChatMessage> page = all.sublist(start, end);
    return ChatMessagePage(
      messages: page,
      hasMore: start > 0,
      nextCursor: start > 0 && page.isNotEmpty
          ? ChatCursor(
              beforeId:
                  page.first.id.isEmpty ? page.first.localId : page.first.id)
          : null,
    );
  }

  @override
  Future<ChatSendResult> sendChatMessage(
    String conversationId,
    ChatDraft draft,
  ) async {
    await _wait();
    _requireLogin();
    final String text = draft.text.trim();
    if (text.isEmpty) {
      throw _error('消息不能为空');
    }
    final _DemoChatState state = _ensureChat(conversationId);
    final String recordId = draft.recordId.isEmpty
        ? '${DateTime.now().microsecondsSinceEpoch}'
        : draft.recordId;
    final DateTime now = DateTime.now();
    final int mid = ++_chatMid;
    final TiebaChatMessage sent = TiebaChatMessage(
      id: '$mid',
      localId: '${mid * 100}',
      recordId: recordId,
      conversationId: conversationId,
      senderUid: _me.uid,
      content: text,
      time: now,
      type: draft.type,
      status: TiebaChatMessageStatus.sent,
      isRead: state.peerReadMid >= mid,
    );
    // 同一个 recordId 重试时替换旧的失败记录，而不是追加第二条。
    final int existing = state.messages
        .indexWhere((TiebaChatMessage message) => message.recordId == recordId);
    if (existing >= 0) {
      state.messages[existing] = sent;
    } else {
      state.messages.add(sent);
    }
    return ChatSendResult(message: sent);
  }

  @override
  Future<int> getChatUnread() async {
    await _wait();
    _requireLogin();
    _seedChats();
    return _chatStates.values
        .fold<int>(0, (int sum, _DemoChatState state) => sum + state.unread);
  }

  @override
  Future<void> markChatRead(String conversationId, String lastMessageId) async {
    await _wait();
    _requireLogin();
    final _DemoChatState state = _ensureChat(conversationId);
    state.unread = 0;
    for (int i = 0; i < state.messages.length; i++) {
      final TiebaChatMessage message = state.messages[i];
      if (message.senderUid != _me.uid && !message.isRead) {
        state.messages[i] = message.copyWith(isRead: true);
      }
    }
  }

  @override
  Future<ChatMaskSettings> getChatMask(String conversationId) async {
    await _wait();
    _requireLogin();
    final _DemoChatState state = _ensureChat(conversationId);
    return ChatMaskSettings(
      userId: conversationId,
      muteNotifications: state.muted,
      blocked: state.blocked,
      remindMask: state.muted ? 1 : 0,
      maskedUids: <String>{
        for (final _DemoChatState item in _chatStates.values)
          if (item.blocked) item.peer.uid,
      },
    );
  }

  @override
  Future<void> updateChatMask(ChatMaskSettings settings) async {
    await _wait();
    _requireLogin();
    final _DemoChatState state = _ensureChat(settings.userId);
    // 屏蔽走 TiebaBlockSettings；IM 设置只负责免打扰。
    state.muted = settings.muteNotifications;
  }

  @override
  Future<TiebaConversation?> getChatPeer(String conversationId) async {
    await _wait();
    _requireLogin();
    _seedChats();
    final _DemoChatState? state = _chatStates[conversationId];
    if (state != null) return _conversationView(state);
    final _Persona peer = _personaByUid(conversationId);
    return TiebaConversation(
      id: peer.uid,
      peerUid: peer.uid,
      title: peer.name,
      avatar: peer.avatar,
      groupType: 6,
    );
  }

  // ── 通知中心：吧友互助 / 吧广播 ──────────────────────────────────────────

  bool _mutualHelpMasked = false;
  final bool _broadcastUnread = true;

  @override
  Future<TiebaNotificationOverview> getNotificationOverview() async {
    await _wait();
    if (!loggedIn) return TiebaNotificationOverview.empty;
    final DateTime now = DateTime.now();
    return TiebaNotificationOverview(
      mutualHelp: TiebaMutualHelpNotice(
        visible: true,
        unread: 3,
        latestTime: now.subtract(const Duration(minutes: 16)),
        masked: _mutualHelpMasked,
      ),
      broadcast: TiebaBroadcastNotice(
        unread: _broadcastUnread,
        latestTime: now.subtract(const Duration(minutes: 16)),
        title: '期末考试安排已发布，请提前查看考场',
        summary: '本学期期末考试将于 7 月 8 日开始，具体考场安排请查看附件。',
      ),
    );
  }

  @override
  Future<bool> getMutualHelpMasked() async {
    await _wait();
    return _mutualHelpMasked;
  }

  @override
  Future<void> setMutualHelpMasked(bool masked) async {
    await _wait();
    _requireLogin();
    _mutualHelpMasked = masked;
  }

  @override
  Future<TiebaBroadcastPage> getBroadcastHistory({
    required String forumId,
    int cursor = 0,
    int count = 15,
  }) async {
    await _wait();
    _requireLogin();
    final List<TiebaBroadcastItem> all = _demoBroadcasts(forumId);
    final int start = cursor <= 0
        ? 0
        : all.indexWhere((TiebaBroadcastItem item) => item.id == '$cursor') + 1;
    final int from = start <= 0 ? 0 : start;
    final List<TiebaBroadcastItem> page =
        all.skip(from).take(count <= 0 ? 15 : count).toList(growable: false);
    final int next = page.isEmpty ? 0 : (int.tryParse(page.last.id) ?? 0);
    return TiebaBroadcastPage(
      items: page,
      hasMore: from + page.length < all.length,
      nextCursor: next,
    );
  }

  @override
  Future<List<TiebaBroadcastItem>> getBroadcastFeed({int limit = 80}) async {
    await _wait();
    if (!loggedIn) return const <TiebaBroadcastItem>[];
    final DateTime now = DateTime.now();
    final List<_ForumSeed> forums = _forums.take(3).toList(growable: false);
    final List<TiebaBroadcastItem> items = <TiebaBroadcastItem>[
      TiebaBroadcastItem(
        id: '910000000000000001',
        title: '今天的晚霞好像被打翻了',
        content: '从图书馆出来刚好赶上，整片天都是橘红色的。手机拍不出十分之一，但还是想留一张。',
        picUrl: 'https://picsum.photos/seed/tieba-broadcast-sunset/240/180',
        publishTime: now.subtract(const Duration(minutes: 36)),
        commentCount: 153,
        likeCount: 247,
        shareCount: 7,
        threadId: '8301124590',
        forumId: forums[0].fid,
        forumName: forums[0].name,
        forumAvatar: forums[0].avatar,
      ),
      TiebaBroadcastItem(
        id: '910000000000000002',
        title: '整理了一份新手向的入坑顺序',
        content: '先把基础操作过一遍，再按兴趣挑两三个方向练手。不要一开始就把所有装备都买齐，真的用不上。',
        publishTime: now.subtract(const Duration(hours: 2)),
        commentCount: 312,
        likeCount: 1003,
        shareCount: 21,
        threadId: '8324419027',
        forumId: forums[1].fid,
        forumName: forums[1].name,
        forumAvatar: forums[1].avatar,
      ),
      TiebaBroadcastItem(
        id: '910000000000000003',
        title: '周末球场有人来吗',
        content: '下午三点老地方，缺两个人。水平不限，主要想凑个整场。',
        picUrl: 'https://picsum.photos/seed/tieba-broadcast-ball/240/180',
        publishTime: now.subtract(const Duration(hours: 5)),
        commentCount: 184,
        likeCount: 413,
        shareCount: 0,
        forumId: forums[2].fid,
        forumName: forums[2].name,
        forumAvatar: forums[2].avatar,
      ),
      TiebaBroadcastItem(
        id: '910000000000000004',
        title: '关于吧规更新的一点说明',
        content: '即日起禁止发布账号交易、代练与广告引流信息。违规内容会直接删除，情节严重者封禁处理。',
        publishTime: now.subtract(const Duration(days: 1, hours: 3)),
        commentCount: 267,
        likeCount: 3886,
        shareCount: 10,
        threadId: '8334012580',
        forumId: forums[0].fid,
        forumName: forums[0].name,
        forumAvatar: forums[0].avatar,
      ),
      TiebaBroadcastItem(
        id: '910000000000000005',
        title: '新版本体验反馈集中帖',
        content: '更新后遇到问题可以先在这里回帖，尽量带上机型和复现步骤，方便统一排查。',
        publishTime: now.subtract(const Duration(days: 1, hours: 9)),
        commentCount: 62,
        likeCount: 239,
        shareCount: 1,
        forumId: forums[1].fid,
        forumName: forums[1].name,
        forumAvatar: forums[1].avatar,
      ),
      TiebaBroadcastItem(
        id: '910000000000000006',
        title: '这周的吧友作品合集',
        content: '挑了十几张最近的投稿，风景、人像和静物都有。已征得作者同意，转载请注明出处。',
        picUrl: 'https://picsum.photos/seed/tieba-broadcast-photo/240/180',
        publishTime: now.subtract(const Duration(days: 2, hours: 4)),
        commentCount: 67,
        likeCount: 2536,
        shareCount: 14,
        threadId: '8347721055',
        forumId: forums[2].fid,
        forumName: forums[2].name,
        forumAvatar: forums[2].avatar,
      ),
    ];
    return items.take(limit <= 0 ? 80 : limit).toList(growable: false);
  }

  @override
  Future<Map<String, int>> refreshBroadcastPv({
    required String forumId,
    required List<String> bcastIds,
  }) async {
    await _wait();
    return <String, int>{
      for (final String id in bcastIds) id: 1000 + _stableHash(id) % 4000,
    };
  }

  @override
  Future<TiebaBroadcastQuota?> getBroadcastQuota(String forumId) async {
    await _wait();
    if (!loggedIn) return null;
    return const TiebaBroadcastQuota(used: 3, total: 5);
  }

  List<TiebaBroadcastItem> _demoBroadcasts(String forumId) {
    final DateTime now = DateTime.now();
    return <TiebaBroadcastItem>[
      TiebaBroadcastItem(
        id: '900000000000000001',
        title: '关于期末考试安排的通知',
        content: '本学期期末考试将于 7 月 8 日开始，具体考场安排请查看附件。请同学们提前 15 分钟到场，携带学生证。',
        publishTime: now.subtract(const Duration(days: 2)),
        pushUserCount: 12480,
        pv: 3041,
        threadId: '8301124590',
        forumId: forumId,
      ),
      TiebaBroadcastItem(
        id: '900000000000000002',
        title: '吧规更新：禁止发布交易信息',
        content:
            '即日起，本吧禁止发布任何形式的账号交易、代练、广告与引流信息。违规内容将直接删除，并视情节给予封禁处理；屡次违规者加重处罚。',
        publishTime: now.subtract(const Duration(days: 4)),
        pushUserCount: 12480,
        pv: 1926,
        forumId: forumId,
      ),
      TiebaBroadcastItem(
        id: '900000000000000003',
        title: '吧头像已更新',
        content: '吧头像已更新，欢迎回来看看。',
        publishTime: now.subtract(const Duration(days: 6)),
        pushUserCount: 9310,
        pv: 842,
        forumId: forumId,
      ),
    ];
  }

  // ── 数据辅助 ────────────────────────────────────────────────────────────

  static String _normalizeForum(String value) {
    String name = value.trim();
    if (name.endsWith('吧') && name.length > 1) {
      name = name.substring(0, name.length - 1);
    }
    return name;
  }

  static int _stableHash(String value) {
    int hash = 0;
    for (final int code in value.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return hash;
  }

  static String _stableTid(String key) =>
      '${1000000000 + _stableHash(key) % 8000000000}';

  static String _unixAgo(Duration ago) =>
      '${DateTime.now().subtract(ago).millisecondsSinceEpoch ~/ 1000}';

  static String _titleFor(String kw, int index, {bool good = false}) {
    if (good) {
      final String template =
          _goodTitleTemplates[index % _goodTitleTemplates.length];
      return template.replaceAll('{kw}', kw);
    }
    final String topic = _forumTopics[kw] ?? kw;
    final String template =
        _generalTitleTemplates[index % _generalTitleTemplates.length];
    return template.replaceAll('{kw}', topic);
  }

  static String _openingFor(String kw, int index) {
    final String opening =
        _openings[index % _openings.length].replaceAll('{kw}', kw);
    return opening;
  }
}

const List<String> _goodTitleTemplates = <String>[
  '【整理】{kw}常用资料汇总（持续更新）',
  '【新手向】{kw}入门避坑指南',
  '【长期更新】{kw}每周见闻记录',
  '【经验】用了半年{kw}，留下这些体会',
  '【合集】{kw}值得收藏的十个帖子',
  '【讨论】{kw}接下来会往哪个方向走',
  '【实测】{kw}的几个常见误区',
  '【总结】{kw}这一年的变化',
];

const List<String> _generalTitleTemplates = <String>[
  '关于{kw}，想听听大家的意见',
  '最近在{kw}上踩的一个坑',
  '整理了一份{kw}入门资料，给需要的人',
  '第一次认真尝试{kw}，有几个问题',
  '{kw}有什么值得推荐的吗',
  '说说我为什么开始关注{kw}',
  '{kw}新手最容易忽略的几件事',
  '今天在{kw}遇到一件挺有意思的事',
  '有没有人和我一样，对{kw}又爱又恨',
  '{kw}相关，伸手党求个方向',
  '记录一下这周在{kw}上的收获',
  '有没有{kw}的老手，帮忙看看这个思路',
  '关于{kw}，我可能一直都做错了',
  '最近在{kw}上花的时间有点多',
  '{kw}小白的第一周，慢慢摸索',
  '分享一个{kw}的小技巧，亲测有效',
  '大家平时是怎么安排{kw}的',
  '{kw}做到现在，最大的感受是什么',
  '想入坑{kw}，先从哪里开始比较好',
  '关于{kw}，有几个问题想请教',
  '最近{kw}的体验有点不太好，是我的问题吗',
  '{kw}相关，整理了一些常见误区',
  '聊聊{kw}里那些看起来简单其实很难的事',
  '有没有人愿意交流一下{kw}的经验',
];

const List<String> _openings = <String>[
  '先把背景说一下：这件事在我这里已经持续了一段时间，最近终于有空整理。',
  '这个问题困扰我挺久了，自己查了一些资料，还是想听听有经验的人怎么说。',
  '周末整理东西的时候翻出来的，觉得有点意思，就顺手记一下。',
  '第一次发帖，如果有说得不对的地方，大家轻点拍。',
  '看到前面有人问类似的问题，干脆单独开一帖，把自己的做法写清楚。',
  '简单记录一下最近的一段经历，不一定对所有人都有用。',
];

const Map<String, String> _forumTopics = <String, String>{
  '猫': '养猫',
  '图片': '拍照',
  '钢笔': '玩笔',
  '摄影': '拍照片',
  '机械键盘': '键盘',
  '单机游戏': '单机游戏',
  '碧蓝航线': '碧蓝航线',
  '孙笑川': '孙笑川',
  '宫漫': '宫漫',
  '核战避难所': '核战避难所',
  '抗压背锅': '抗压背锅',
  '足球': '看球',
};

const List<String> _photoKeys = <String>[
  'coffee',
  'cat',
  'city',
  'desk',
  'food',
  'forest',
  'game',
  'keyboard',
  'night',
  'plants',
  'sea',
  'train',
  'camera',
  'books',
  'rain',
];

class _DemoReportEntry {
  const _DemoReportEntry({
    required this.record,
    required this.progress,
  });

  final TiebaReportRecord record;
  final TiebaReportProgress progress;
}

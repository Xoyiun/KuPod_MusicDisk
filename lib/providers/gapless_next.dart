import '../data/models/song.dart';

/// 已接到原生播放列表、等着自动播过去的下一首。
///
/// 原生换歌时只会告诉我们「现在播的是带着这个 [token] 的项」，
/// 其余账目都以接上那一刻的快照为准。
class GaplessNext {
  GaplessNext({
    required this.token,
    required this.fromSongId,
    required this.fromIndex,
    required this.nextIndex,
    required this.queueRevision,
    required this.song,
    required this.quality,
    required this.loudnessLufs,
    required this.loudnessPeakDb,
  });

  final int token;
  final String fromSongId;
  final int fromIndex;
  final int nextIndex;
  final int queueRevision;
  final Song song;
  final String? quality;
  final double? loudnessLufs;
  final double? loudnessPeakDb;

  /// 当前曲已经全部缓冲完：此后播放器再报错，出错的就只可能是下一首。
  bool currentFullyBuffered = false;

  /// 队列和当前曲都还是接上时的样子，下一首也仍然是它。
  bool matches({
    required String? currentSongId,
    required int currentIndex,
    required int queueRevision,
    required int? expectedNextIndex,
    required String? expectedNextSongId,
  }) =>
      currentSongId == fromSongId &&
      currentIndex == fromIndex &&
      queueRevision == this.queueRevision &&
      expectedNextIndex == nextIndex &&
      expectedNextSongId == song.id;
}

enum GaplessTransition {
  /// 与换歌无关的事件，或同一首的重复通知。
  none,

  /// 播放器已经自动播到接好的下一首。
  advance,

  /// 播放器播到了一首已经作废的预排歌曲，要按当前队列重新决定下一首。
  stale,
}

/// 判断原生报上来的当前项（[itemToken]，普通载入的歌为 null）代表什么。
GaplessTransition classifyGaplessTransition({
  required int? itemToken,
  required int? playingToken,
  required int? attachedToken,
  required bool attachedValid,
}) {
  if (itemToken == null || itemToken == playingToken) {
    return GaplessTransition.none;
  }
  return itemToken == attachedToken && attachedValid
      ? GaplessTransition.advance
      : GaplessTransition.stale;
}

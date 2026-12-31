import 'dart:convert';

import '../../../data/models/song.dart';

const _name = 'Track name';
const _artist = 'Artist name';
const _album = 'Album';
const _playlist = 'Playlist name';
const _seconds = 'Duration (seconds)';
const _hash = 'Kugou hash';
const _albumId = 'Kugou album ID';
const _audioId = 'Kugou audio ID';

/// 把歌单转成 CSV：前几栏给其他平台的转换工具配对，酷狗栏位用来准确还原。
///
/// 只含歌曲资料，不含账号与播放地址。
String encodePlaylistCsv(String name, List<Song> songs) {
  String cell(String value) => value.contains(RegExp('[",\r\n]'))
      ? '"${value.replaceAll('"', '""')}"'
      : value;
  final rows = [
    [_name, _artist, _album, _playlist, _seconds, _hash, _albumId, _audioId],
    for (final song in songs)
      [
        song.displayName,
        isUnknownArtist(song.artist) ? '' : song.artist,
        isUnknownAlbum(song.album) ? '' : song.album,
        name,
        '${song.duration.inSeconds}',
        song.id,
        song.albumId ?? '',
        song.albumAudioId ?? '',
      ],
  ];
  // 开头的 BOM 让 Excel 认出 UTF-8，否则中文会变成乱码。
  return '\uFEFF${rows.map((row) => '${row.map(cell).join(',')}\r\n').join()}';
}

/// 读回 [encodePlaylistCsv] 的歌曲；格式不符时抛出 [FormatException]。
List<Song> decodePlaylistCsv(List<int> bytes) {
  final rows = _parse(utf8.decode(bytes).replaceFirst('\uFEFF', ''));
  final header = rows.isEmpty ? const <String>[] : rows.first;
  if (!header.contains(_name) || !header.contains(_hash)) {
    throw const FormatException('playlist csv header');
  }
  final songs = <Song>[];
  for (final row in rows.skip(1)) {
    String value(String column) {
      final i = header.indexOf(column);
      return i < 0 || i >= row.length ? '' : row[i].trim();
    }

    final hash = value(_hash).toLowerCase();
    final title = value(_name);
    if (hash.isEmpty && title.isEmpty) continue;
    // 会拼进加歌请求，不接受其他字符。
    if (!RegExp(r'^[0-9a-z]+$').hasMatch(hash)) {
      throw const FormatException('song hash');
    }
    final albumId = value(_albumId);
    songs.add(
      Song(
        id: hash,
        title: title,
        artist: value(_artist),
        album: value(_album),
        albumId: int.tryParse(albumId) == null ? null : albumId,
        albumAudioId: value(_audioId),
        duration: Duration(seconds: int.tryParse(value(_seconds)) ?? 0),
        isOnline: true,
      ),
    );
  }
  return songs;
}

List<List<String>> _parse(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endCell() {
    row.add(cell.toString());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (row.length > 1 || row.first.isNotEmpty) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (quoted) {
      if (char != '"') {
        cell.write(char);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (char == '"') {
      quoted = true;
    } else if (char == ',') {
      endCell();
    } else if (char == '\n') {
      endRow();
    } else if (char != '\r') {
      cell.write(char);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

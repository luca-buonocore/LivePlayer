import 'dart:io';
import 'dart:typed_data';

/// The length of the m4a/mp4 file [file] as its header says (the "mvhd"
/// box), in milliseconds; null for another format, a fragmented file
/// (no length in the header) or a file that cannot be read. Reads only box
/// headers, not the audio.
Future<int?> m4aDurationMs(File file) async {
  RandomAccessFile? raf;
  try {
    raf = await file.open();
    final length = await raf.length();
    final moov = await _findBox(raf, 0, length, 'moov');
    if (moov == null) return null;
    final mvhd = await _findBox(raf, moov.$1 + moov.$3, moov.$1 + moov.$2, 'mvhd');
    if (mvhd == null) return null;
    await raf.setPosition(mvhd.$1 + mvhd.$3);
    final body = await raf.read(32);
    if (body.length < 20) return null;
    final data = ByteData.sublistView(body);
    final int timescale;
    final int duration;
    if (body[0] == 1) {
      if (body.length < 32) return null;
      timescale = data.getUint32(20);
      duration = data.getUint64(24);
    } else {
      timescale = data.getUint32(12);
      duration = data.getUint32(16);
    }
    if (timescale == 0 || duration == 0 || duration == 0xFFFFFFFF) return null;
    return duration * 1000 ~/ timescale;
  } on Object {
    return null;
  } finally {
    await raf?.close();
  }
}

/// The box [kind] among the boxes from [start] to [end]: (offset, size,
/// header size).
Future<(int, int, int)?> _findBox(RandomAccessFile raf, int start, int end, String kind) async {
  var offset = start;
  for (var i = 0; i < 256 && offset + 8 <= end; i++) {
    await raf.setPosition(offset);
    final header = await raf.read(16);
    if (header.length < 8) return null;
    final data = ByteData.sublistView(header);
    var size = data.getUint32(0);
    var headerSize = 8;
    if (size == 1) {
      if (header.length < 16) return null;
      size = data.getUint64(8);
      headerSize = 16;
    } else if (size == 0) {
      size = end - offset; // to the end
    }
    if (size < headerSize) return null;
    if (String.fromCharCodes(header.sublist(4, 8)) == kind) return (offset, size, headerSize);
    offset += size;
  }
  return null;
}

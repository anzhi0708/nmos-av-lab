import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/studio_controller.dart';

void main() {
  test('portable FFmpeg stays local even with a missing encoder', () {
    final dir = Directory.systemTemp.createTempSync('Studio 便携 #');
    addTearDown(() => dir.deleteSync(recursive: true));
    String resolve() => resolveStudioFfmpeg(windowsDirectory: dir);
    expect(resolve(), 'ffmpeg');
    final encoder = File.fromUri(dir.uri.resolve('ffmpeg.exe'))..createSync();
    expect(resolve(), encoder.absolute.path);
    File.fromUri(dir.uri.resolve('studio.portable')).createSync();
    encoder.deleteSync();
    expect(resolve(), encoder.absolute.path);
  });
}

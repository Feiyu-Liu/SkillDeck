import 'dart:io';

import 'package:skills_cloud/cloud_file_io.dart';
import 'package:test/test.dart';

void main() {
  test(
    'file operations retry Windows sharing failures only on Windows',
    () async {
      for (final code in [5, 32, 33]) {
        var attempts = 0;
        final result = retryWindowsFileOperation(() async {
          if (++attempts == 1) {
            throw FileSystemException('fixture', null, OSError('', code));
          }
          return 'done';
        });
        if (Platform.isWindows) {
          expect(await result, 'done');
          expect(attempts, 2);
        } else {
          await expectLater(result, throwsA(isA<FileSystemException>()));
          expect(attempts, 1);
        }
      }
    },
  );

  test(
    'missing paths have a separate classification from unreadable paths',
    () {
      for (final code in [2, 3]) {
        expect(
          isCloudPathMissing(
            FileSystemException('fixture', null, OSError('', code)),
          ),
          isTrue,
        );
      }
      expect(
        isCloudPathMissing(
          const FileSystemException('fixture', null, OSError('', 5)),
        ),
        isFalse,
      );
    },
  );
}

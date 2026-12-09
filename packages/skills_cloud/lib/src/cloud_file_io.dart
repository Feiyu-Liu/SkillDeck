import 'dart:io';

bool isCloudPathMissing(FileSystemException error) =>
    error is PathNotFoundException ||
    const {2, 3}.contains(error.osError?.errorCode);

bool _isWindowsSharingViolation(FileSystemException error) =>
    Platform.isWindows && const {5, 32, 33}.contains(error.osError?.errorCode);

/// Retry a file operation briefly while a Windows process holds the file open.
Future<T> retryWindowsFileOperation<T>(Future<T> Function() operation) async {
  const attempts = 6;
  for (var attempt = 1; ; attempt++) {
    try {
      return await operation();
    } on FileSystemException catch (error) {
      if (!_isWindowsSharingViolation(error) || attempt == attempts) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 10 << (attempt - 1)));
    }
  }
}

/// Returns whether scratch is gone. A lingering Windows handle can defer cleanup.
Future<bool> deleteCloudScratch(
  FileSystemEntity scratch, {
  bool recursive = false,
}) async {
  try {
    if (Platform.isWindows || await scratch.exists()) {
      await retryWindowsFileOperation(
        () => scratch.delete(recursive: recursive),
      );
    }
    return true;
  } on FileSystemException catch (error) {
    if (isCloudPathMissing(error)) return true;
    if (_isWindowsSharingViolation(error)) return false;
    rethrow;
  }
}

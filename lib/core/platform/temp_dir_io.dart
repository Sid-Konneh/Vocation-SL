import 'dart:io';

/// A writable folder for short-lived files (voice notes before upload).
String tempDirPath() => Directory.systemTemp.path;

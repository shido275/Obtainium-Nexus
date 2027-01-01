String _baseName(String path) => path.replaceAll('\\', '/').split('/').last;

bool isOldAppDownloadFile({
  required String candidatePath,
  required String currentPath,
  required String appId,
}) {
  final candidateName = _baseName(candidatePath);
  final currentName = _baseName(currentPath);
  return candidateName != currentName && candidateName.startsWith('$appId-');
}

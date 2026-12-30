// Containers handled by the library, preview and portrait picker.
// Codec support is determined by the platform player when opening a file.
const videoMimeByExtension = {
  'mp4': 'video/mp4',
  'webm': 'video/webm',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'm4v': 'video/x-m4v',
};

bool isVideoPath(String path) {
  final dot = path.lastIndexOf('.');
  return dot > 0 &&
      videoMimeByExtension.containsKey(path.substring(dot + 1).toLowerCase());
}

typedef PortraitCrop = ({
  double zoom,
  double x,
  double y,
  int startMs,
  int? endMs,
});

const PortraitCrop fullPortrait = (
  zoom: 1.0,
  x: 0.0,
  y: 0.0,
  startMs: 0,
  endMs: null,
);

extension PortraitCropData on PortraitCrop {
  Map<String, Object> toJson() => {
    'zoom': zoom,
    'x': x,
    'y': y,
    'startMs': startMs,
    if (endMs != null) 'endMs': endMs!,
  };
}

Map<String, PortraitCrop> readPortraitCrops(Object? data) {
  final result = <String, PortraitCrop>{};
  if (data is! Map) return result;
  for (final entry in data.entries) {
    final value = entry.value;
    if (entry.key is! String || value is! Map) continue;
    final start = value['startMs'];
    final end = value['endMs'];
    final zoom = value['zoom'], x = value['x'], y = value['y'];
    if (start is! int ||
        start < 0 ||
        (end != null && (end is! int || end <= start)) ||
        zoom is! num ||
        x is! num ||
        y is! num)
      continue;
    result[entry.key as String] = (
      startMs: start,
      endMs: end as int?,
      zoom: zoom.clamp(1, 5).toDouble(),
      x: x.clamp(-1, 1).toDouble(),
      y: y.clamp(-1, 1).toDouble(),
    );
  }
  return Map.unmodifiable(result);
}

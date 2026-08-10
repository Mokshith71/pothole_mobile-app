/// A single detection produced by the on-device model for one frame,
/// before it's sent to the backend. Mirrors the backend's DetectionIn schema.
class PotholeDetection {
  final double confidence;
  final double bboxAreaRatio; // bbox area / frame area, 0-1
  final double x1, y1, x2, y2; // pixel coords in the ORIGINAL frame, for overlay drawing

  PotholeDetection({
    required this.confidence,
    required this.bboxAreaRatio,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  @override
  String toString() =>
      'PotholeDetection(conf: ${confidence.toStringAsFixed(2)}, '
      'areaRatio: ${bboxAreaRatio.toStringAsFixed(4)})';
}

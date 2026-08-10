import 'dart:typed_data';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../models/pothole_detection.dart';

/// Runs the exported YOLOv8 TFLite model on camera frames.
///
/// IMPORTANT: this assumes the model was exported at imgsz=640 and that
/// the output tensor shape is [1, 5, N] -- (cx, cy, w, h, confidence) for
/// N anchor points, single class (pothole). Ultralytics' TFLite export
/// sometimes produces [1, N, 5] instead depending on version. Before
/// relying on this in the field:
///
///   1. Run export_tflite.py, note the printed output shape.
///   2. If it's [1, N, 5] instead of [1, 5, N], swap the indexing in
///      `_decodeOutput` below (loop over axis 1 instead of axis 2).
class DetectionService {
  static const int inputSize = 640;
  static const double confThreshold = 0.4;
  static const double iouThreshold = 0.45;

  Interpreter? _interpreter;

  Future<void> loadModel() async {
    _interpreter = await Interpreter.fromAsset('assets/model/pothole.tflite');
  }

  void dispose() {
    _interpreter?.close();
  }

  /// Runs detection on a single camera frame. Returns an empty list if no
  /// potholes clear the confidence threshold.
  List<PotholeDetection> detect(CameraImage cameraImage) {
    final interpreter = _interpreter;
    if (interpreter == null) {
      throw StateError('Call loadModel() before detect()');
    }

    final rgbImage = _cameraImageToRgb(cameraImage);
    final originalWidth = rgbImage.width;
    final originalHeight = rgbImage.height;

    final (input, scale, padX, padY) = _letterbox(rgbImage, inputSize);

    // Output shape [1, 5, N] -- allocate matching buffer.
    final outputShape = interpreter.getOutputTensor(0).shape;
    final numAnchors = outputShape.last;
    final output = List.generate(
      1,
      (_) => List.generate(5, (_) => List.filled(numAnchors, 0.0)),
    );

    interpreter.run(input, output);

    return _decodeOutput(
      output[0],
      scale: scale,
      padX: padX,
      padY: padY,
      originalWidth: originalWidth,
      originalHeight: originalHeight,
    );
  }

  // --- Preprocessing -------------------------------------------------

  /// Converts a camera frame (YUV420 on Android, BGRA8888 on iOS) to an
  /// RGB `image` package Image for resizing/letterboxing.
  img.Image _cameraImageToRgb(CameraImage cameraImage) {
    if (cameraImage.format.group == ImageFormatGroup.bgra8888) {
      return img.Image.fromBytes(
        width: cameraImage.width,
        height: cameraImage.height,
        bytes: cameraImage.planes[0].bytes.buffer,
        order: img.ChannelOrder.bgra,
      );
    }

    // YUV420 (Android default) -> RGB conversion.
    final width = cameraImage.width;
    final height = cameraImage.height;
    final image = img.Image(width: width, height: height);

    final yPlane = cameraImage.planes[0];
    final uPlane = cameraImage.planes[1];
    final vPlane = cameraImage.planes[2];
    final yRowStride = yPlane.bytesPerRow;
    final uvRowStride = uPlane.bytesPerRow;
    final uvPixelStride = uPlane.bytesPerPixel ?? 1;

    for (int row = 0; row < height; row++) {
      for (int col = 0; col < width; col++) {
        final yIndex = row * yRowStride + col;
        final uvRow = row ~/ 2;
        final uvCol = col ~/ 2;
        final uvIndex = uvRow * uvRowStride + uvCol * uvPixelStride;

        final y = yPlane.bytes[yIndex];
        final u = uPlane.bytes[uvIndex];
        final v = vPlane.bytes[uvIndex];

        final r = (y + 1.402 * (v - 128)).clamp(0, 255).toInt();
        final g = (y - 0.344136 * (u - 128) - 0.714136 * (v - 128))
            .clamp(0, 255)
            .toInt();
        final b = (y + 1.772 * (u - 128)).clamp(0, 255).toInt();

        image.setPixelRgb(col, row, r, g, b);
      }
    }
    return image;
  }

  /// Resizes+pads the image to a square `size x size` canvas while
  /// preserving aspect ratio (letterboxing), then normalizes to [0,1] as a
  /// Float32 4D tensor [1, size, size, 3]. Returns the tensor plus the
  /// scale/padding needed to map detections back to original coordinates.
  (List, double, double, double) _letterbox(img.Image image, int size) {
    final scale = min(size / image.width, size / image.height);
    final newWidth = (image.width * scale).round();
    final newHeight = (image.height * scale).round();

    final resized = img.copyResize(image, width: newWidth, height: newHeight);

    final padX = (size - newWidth) / 2;
    final padY = (size - newHeight) / 2;

    final canvas = img.Image(width: size, height: size);
    img.fill(canvas, color: img.ColorRgb8(114, 114, 114)); // standard YOLO gray pad
    img.compositeImage(canvas, resized, dstX: padX.round(), dstY: padY.round());

    final input = List.generate(
      1,
      (_) => List.generate(
        size,
        (y) => List.generate(size, (x) {
          final pixel = canvas.getPixel(x, y);
          return [pixel.r / 255.0, pixel.g / 255.0, pixel.b / 255.0];
        }),
      ),
    );

    return (input, scale, padX, padY);
  }

  // --- Postprocessing --------------------------------------------------

  List<PotholeDetection> _decodeOutput(
    List<List<double>> output, {
    required double scale,
    required double padX,
    required double padY,
    required int originalWidth,
    required int originalHeight,
  }) {
    final numAnchors = output[0].length;
    final candidates = <PotholeDetection>[];

    for (int i = 0; i < numAnchors; i++) {
      final conf = output[4][i];
      if (conf < confThreshold) continue;

      final cx = output[0][i];
      final cy = output[1][i];
      final w = output[2][i];
      final h = output[3][i];

      // Box coords come out in the 640x640 letterboxed space -- undo
      // letterbox padding/scaling to map back to the original frame.
      final x1 = (cx - w / 2 - padX) / scale;
      final y1 = (cy - h / 2 - padY) / scale;
      final x2 = (cx + w / 2 - padX) / scale;
      final y2 = (cy + h / 2 - padY) / scale;

      final clampedX1 = x1.clamp(0, originalWidth.toDouble());
      final clampedY1 = y1.clamp(0, originalHeight.toDouble());
      final clampedX2 = x2.clamp(0, originalWidth.toDouble());
      final clampedY2 = y2.clamp(0, originalHeight.toDouble());

      final boxArea = (clampedX2 - clampedX1) * (clampedY2 - clampedY1);
      final frameArea = (originalWidth * originalHeight).toDouble();

      candidates.add(PotholeDetection(
        confidence: conf,
        bboxAreaRatio: boxArea / frameArea,
        x1: clampedX1.toDouble(),
        y1: clampedY1.toDouble(),
        x2: clampedX2.toDouble(),
        y2: clampedY2.toDouble(),
      ));
    }

    return _nonMaxSuppression(candidates);
  }

  /// Standard greedy NMS: keeps the highest-confidence box in each cluster
  /// of overlapping boxes, discarding the rest.
  List<PotholeDetection> _nonMaxSuppression(List<PotholeDetection> boxes) {
    boxes.sort((a, b) => b.confidence.compareTo(a.confidence));
    final kept = <PotholeDetection>[];

    for (final candidate in boxes) {
      bool overlapsKept = false;
      for (final k in kept) {
        if (_iou(candidate, k) > iouThreshold) {
          overlapsKept = true;
          break;
        }
      }
      if (!overlapsKept) kept.add(candidate);
    }
    return kept;
  }

  double _iou(PotholeDetection a, PotholeDetection b) {
    final interX1 = max(a.x1, b.x1);
    final interY1 = max(a.y1, b.y1);
    final interX2 = min(a.x2, b.x2);
    final interY2 = min(a.y2, b.y2);

    final interArea = max(0, interX2 - interX1) * max(0, interY2 - interY1);
    final areaA = (a.x2 - a.x1) * (a.y2 - a.y1);
    final areaB = (b.x2 - b.x1) * (b.y2 - b.y1);

    final unionArea = areaA + areaB - interArea;
    if (unionArea <= 0) return 0;
    return interArea / unionArea;
  }
}

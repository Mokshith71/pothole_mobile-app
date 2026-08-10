import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/detection_service.dart';
import '../services/location_service.dart';

class CameraScreen extends StatefulWidget {
  final String apiBaseUrl;
  final String deviceId;

  const CameraScreen({
    super.key,
    required this.apiBaseUrl,
    required this.deviceId,
  });

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  CameraController? _cameraController;
  final DetectionService _detectionService = DetectionService();
  final LocationService _locationService = LocationService();
  late final ApiService _apiService;

  bool _isBusy = false; // guards against overlapping inference calls
  bool _isRunning = false;
  String _status = 'Initializing...';
  int _detectionCount = 0;

  // Throttle inference to roughly every N ms rather than every single
  // frame -- YOLOv8 on a phone CPU/GPU can't keep up with 30fps, and we
  // don't need it to: potholes stay in frame for multiple frames anyway.
  DateTime _lastInferenceTime = DateTime.fromMillisecondsSinceEpoch(0);
  static const _inferenceInterval = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    _apiService = ApiService(baseUrl: widget.apiBaseUrl, deviceId: widget.deviceId);
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      setState(() => _status = 'Requesting location permission...');
      await _locationService.initialize();

      setState(() => _status = 'Loading model...');
      await _detectionService.loadModel();

      setState(() => _status = 'Starting camera...');
      final cameras = await availableCameras();
      final backCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.medium, // keep frames small -- speeds up inference
        enableAudio: false,
      );
      await controller.initialize();

      setState(() {
        _cameraController = controller;
        _status = 'Ready';
      });
    } catch (e) {
      setState(() => _status = 'Error: $e');
    }
  }

  void _startDetection() {
    final controller = _cameraController;
    if (controller == null) return;

    setState(() => _isRunning = true);
    controller.startImageStream(_onFrame);
  }

  void _stopDetection() {
    _cameraController?.stopImageStream();
    setState(() => _isRunning = false);
  }

  void _onFrame(CameraImage frame) {
    final now = DateTime.now();
    if (_isBusy || now.difference(_lastInferenceTime) < _inferenceInterval) {
      return;
    }
    _isBusy = true;
    _lastInferenceTime = now;

    try {
      final detections = _detectionService.detect(frame);
      final position = _locationService.lastPosition;

      if (detections.isNotEmpty && position != null) {
        setState(() => _detectionCount += detections.length);

        for (final d in detections) {
          // Fire-and-forget -- don't block the capture loop on network I/O.
          _apiService.postDetection(
            latitude: position.latitude,
            longitude: position.longitude,
            confidence: d.confidence,
            bboxAreaRatio: d.bboxAreaRatio,
          );
        }
      }
    } catch (e) {
      // ignore: avoid_print
      print('Inference error: $e');
    } finally {
      _isBusy = false;
    }
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _detectionService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _cameraController;

    return Scaffold(
      appBar: AppBar(title: const Text('Smart Pothole Detection')),
      body: Column(
        children: [
          Expanded(
            child: controller != null && controller.value.isInitialized
                ? CameraPreview(controller)
                : Center(child: Text(_status)),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                Text('Status: $_status'),
                Text('Detections sent this session: $_detectionCount'),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: controller == null
                      ? null
                      : (_isRunning ? _stopDetection : _startDetection),
                  child: Text(_isRunning ? 'Stop' : 'Start Detection'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

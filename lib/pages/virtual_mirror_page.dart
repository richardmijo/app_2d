import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:permission_handler/permission_handler.dart';

import '../painters/shirt_overlay_painter.dart';
import '../utils/ml_kit_utils.dart';

class VirtualMirrorPage extends StatefulWidget {
  const VirtualMirrorPage({super.key});

  @override
  State<VirtualMirrorPage> createState() => _VirtualMirrorPageState();
}

class _VirtualMirrorPageState extends State<VirtualMirrorPage> {
  CameraController? _cameraController;
  PoseDetector? _poseDetector;
  bool _isDetecting = false;
  // List<Pose> _poses = []; // Removed, using landmarks directly
  CameraImage? _cameraImage; // To keep track of image dimensions
  ui.Image? _shirtImage;

  @override
  void initState() {
    super.initState();
    _initializeCamera();
    _loadShirtAsset();
    // Initialize Pose Detector with CPU-based fast inference
    final options = PoseDetectorOptions(mode: PoseDetectionMode.stream);
    _poseDetector = PoseDetector(options: options);
  }

  Future<void> _loadShirtAsset() async {
    try {
      final ByteData data = await rootBundle.load('assets/shirt_unisex.png');
      final Completer<ui.Image> completer = Completer();
      ui.decodeImageFromList(Uint8List.view(data.buffer), (ui.Image img) {
        completer.complete(img);
      });
      final image = await completer.future;
      setState(() {
        _shirtImage = image;
      });
    } catch (e) {
      debugPrint('Error loading shirt asset: $e');
    }
  }

  Future<void> _initializeCamera() async {
    // Request permissions
    await Permission.camera.request();

    try {
      final cameras = await availableCameras();
      // Find front camera
      final camera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      _cameraController = CameraController(
        camera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup
                  .nv21 // ML Kit works best with nv21 on Android
            : ImageFormatGroup.bgra8888, // iOS default
      );

      await _cameraController!.initialize();
      if (!mounted) return;

      // Start streaming
      await _cameraController!.startImageStream(_processCameraImage);

      setState(() {});
    } catch (e) {
      debugPrint('Error initializing camera: $e');
    }
  }

  // Smoothing variables
  PoseLandmark? _lastLeftShoulder;
  PoseLandmark? _lastRightShoulder;
  PoseLandmark? _lastLeftHip;
  PoseLandmark? _lastRightHip;

  // Smoothing Factor (0.0 = no new data, 1.0 = no smoothing)
  // 0.2 means we take 20% of the new position and 80% of the old (Very smooth, slow)
  // 0.5 is balanced.
  final double _smoothingFactor = 0.3;

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isDetecting || _poseDetector == null) return;
    _isDetecting = true;
    _cameraImage = image;

    try {
      final inputImage = MlKitUtils.convertCameraImage(
        image,
        _cameraController!,
      );
      if (inputImage != null) {
        final poses = await _poseDetector!.processImage(inputImage);

        if (mounted && poses.isNotEmpty) {
          // Get the first person detected
          final pose = poses.first;
          var newLeft = pose.landmarks[PoseLandmarkType.leftShoulder];
          var newRight = pose.landmarks[PoseLandmarkType.rightShoulder];

          if (newLeft != null && newRight != null) {
            // Smooth Shoulders
            if (_lastLeftShoulder != null) {
              newLeft = _smoothLandmark(
                _lastLeftShoulder!,
                newLeft,
                _smoothingFactor,
              );
            }
            if (_lastRightShoulder != null) {
              newRight = _smoothLandmark(
                _lastRightShoulder!,
                newRight,
                _smoothingFactor,
              );
            }
            _lastLeftShoulder = newLeft;
            _lastRightShoulder = newRight;

            // Process Hips if available
            var newLeftHip = pose.landmarks[PoseLandmarkType.leftHip];
            var newRightHip = pose.landmarks[PoseLandmarkType.rightHip];

            if (newLeftHip != null && newRightHip != null) {
              if (_lastLeftHip != null) {
                newLeftHip = _smoothLandmark(
                  _lastLeftHip!,
                  newLeftHip,
                  _smoothingFactor,
                );
              }
              if (_lastRightHip != null) {
                newRightHip = _smoothLandmark(
                  _lastRightHip!,
                  newRightHip,
                  _smoothingFactor,
                );
              }
              _lastLeftHip = newLeftHip;
              _lastRightHip = newRightHip;
            }

            setState(() {
              // Trigger rebuild
            });
          }
        }
      }
    } catch (e) {
      debugPrint('Error processing image: $e');
    } finally {
      _isDetecting = false;
    }
  }

  /// Linear Interpolation for stabilizing landmarks
  PoseLandmark _smoothLandmark(
    PoseLandmark oldL,
    PoseLandmark newL,
    double alpha,
  ) {
    double dx = newL.x - oldL.x;
    double dy = newL.y - oldL.y;

    // Simple Low-Pass Filter
    double smoothX = oldL.x + (dx * alpha);
    double smoothY = oldL.y + (dy * alpha);

    // Return new Synthetic Landmark
    return PoseLandmark(
      type: newL.type,
      x: smoothX,
      y: smoothY,
      z: newL.z,
      likelihood: newL.likelihood,
    );
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _poseDetector?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.red)),
      );
    }

    // Handle Camera Preview Aspect Ratio
    final size = MediaQuery.of(context).size;
    var scale = size.aspectRatio * _cameraController!.value.aspectRatio;

    // to prevent distortion, simple check:
    if (scale < 1) scale = 1 / scale;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Camera Preview
          Transform.scale(
            scale: scale,
            child: Center(child: CameraPreview(_cameraController!)),
          ),

          // 2. Overlay (Shirt)
          if (_cameraImage != null &&
              _lastLeftShoulder != null &&
              _shirtImage != null)
            CustomPaint(
              painter: ShirtOverlayPainter(
                leftShoulder: _lastLeftShoulder,
                rightShoulder: _lastRightShoulder,
                leftHip: _lastLeftHip,
                rightHip: _lastRightHip,
                imageSize: Size(
                  _cameraImage!.width.toDouble(),
                  _cameraImage!.height.toDouble(),
                ),
                shirtImage: _shirtImage!,
                cameraLensDirection:
                    _cameraController!.description.lensDirection,
              ),
            ),

          // 3. UI Card
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              decoration: BoxDecoration(
                color: Colors.white.withValues(
                  alpha: 0.15,
                ), // Glassmorphism-ish
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 10,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Icon placeholder (or university logo if available, using standard icon for now)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.school,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 16),
                  const Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Pruébate la camiseta oficial UIDE!",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            shadows: [
                              Shadow(
                                blurRadius: 2,
                                color: Colors.black45,
                                offset: Offset(1, 1),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          "Párate frente a la cámara",
                          style: TextStyle(color: Colors.white70, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

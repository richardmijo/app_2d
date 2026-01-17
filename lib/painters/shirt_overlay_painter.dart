import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

class ShirtOverlayPainter extends CustomPainter {
  final PoseLandmark? leftShoulder;
  final PoseLandmark? rightShoulder;
  final Size imageSize;
  final ui.Image shirtImage;
  final CameraLensDirection cameraLensDirection;

  ShirtOverlayPainter({
    required this.leftShoulder,
    required this.rightShoulder,
    required this.imageSize,
    required this.shirtImage,
    required this.cameraLensDirection,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Calculate Scale
    double scaleX, scaleY;

    bool isRotated = false;
    if (Platform.isAndroid || Platform.isIOS) {
      isRotated = true;
      // Swap width/height because the image is rotated 90deg relative to screen
      scaleX = size.width / imageSize.height;
      scaleY = size.height / imageSize.width;
    } else {
      scaleX = size.width / imageSize.width;
      scaleY = size.height / imageSize.height;
    }

    final double scale = math.max(scaleX, scaleY);

    if (leftShoulder != null && rightShoulder != null) {
      // 2. Transform Coordinates
      Offset left = _transformCoordinate(
        leftShoulder!.x,
        leftShoulder!.y,
        size,
        scale,
        isRotated,
      );
      Offset right = _transformCoordinate(
        rightShoulder!.x,
        rightShoulder!.y,
        size,
        scale,
        isRotated,
      );

      // 3. Calculate Center (Midpoint between shoulders)
      final center = Offset((left.dx + right.dx) / 2, (left.dy + right.dy) / 2);

      // 4. Calculate Rotation Angle
      // Angle of the line connecting shoulders on screen
      double angle = math.atan2(right.dy - left.dy, right.dx - left.dx);

      // 5. Calculate Size
      // Distance between shoulders in screen pixels
      final double dist = (left - right).distance;
      // Multiplier: 2.8x shoulder width for the full shirt width
      final double shirtWidth = dist * 2.8;

      final double aspectRatio = shirtImage.width / shirtImage.height;
      final double shirtHeight = shirtWidth / aspectRatio;

      // 6. Draw with Rotation
      canvas.save();

      // RE-CENTERING LOGIC
      // The midpoint of shoulders (center) should align with the "neck" hole of the shirt.
      // The center of the shirt image is usually vertically lower than the neck.
      // Therefore, we need to draw the shirt image CENTER lower than the shoulder midpoint.
      // Meaning we add to the Y coordinate.

      // Factor 0.36: Shift the image center down by 36% of its height.
      // 0.31 was chin level. 0.40 was chest level.
      // 0.36 should be the base of the neck.
      final double topOffset = shirtHeight * 0.36;

      final drawCenter = center + Offset(0, topOffset);

      canvas.translate(drawCenter.dx, drawCenter.dy);
      canvas.rotate(angle);

      final rect = Rect.fromCenter(
        center: Offset.zero,
        width: shirtWidth,
        height: shirtHeight,
      );

      paintImage(
        canvas: canvas,
        rect: rect,
        image: shirtImage,
        fit: BoxFit.contain,
      );

      canvas.restore();
    }
  }

  Offset _transformCoordinate(
    double x,
    double y,
    Size screenSize,
    double scale,
    bool isRotated,
  ) {
    double xn, yn;

    if (isRotated) {
      // Normalize against the "Rotated" dimensions
      // X is along the short axis (Height of raw image)
      xn = x / imageSize.height;
      // Y is along the long axis (Width of raw image)
      yn = y / imageSize.width;
    } else {
      // Standard Landscape
      xn = x / imageSize.width;
      yn = y / imageSize.height;
    }

    // Direct mapping - NO Axis Swap
    // X maps to Screen Width, Y to Screen Height.
    double rx = xn;
    double ry = yn;

    // Mirroring (Front Camera)
    if (cameraLensDirection == CameraLensDirection.front) {
      rx = 1.0 - rx;
    }

    // Scale to Screen to match "Cover" fit
    double scaledW = isRotated
        ? (imageSize.height * scale)
        : (imageSize.width * scale);
    double scaledH = isRotated
        ? (imageSize.width * scale)
        : (imageSize.height * scale);

    double offsetX = (scaledW - screenSize.width) / 2;
    double offsetY = (scaledH - screenSize.height) / 2;

    double finalX = rx * scaledW - offsetX;
    double finalY = ry * scaledH - offsetY;

    return Offset(finalX, finalY);
  }

  @override
  bool shouldRepaint(covariant ShirtOverlayPainter oldDelegate) {
    return oldDelegate.leftShoulder != leftShoulder ||
        oldDelegate.rightShoulder != rightShoulder ||
        oldDelegate.shirtImage != shirtImage;
  }
}

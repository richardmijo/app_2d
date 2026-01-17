import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

class ShirtOverlayPainter extends CustomPainter {
  final PoseLandmark? leftShoulder;
  final PoseLandmark? rightShoulder;
  final PoseLandmark? leftHip;
  final PoseLandmark? rightHip;
  final Size imageSize;
  final ui.Image shirtImage;
  final CameraLensDirection cameraLensDirection;

  ShirtOverlayPainter({
    required this.leftShoulder,
    required this.rightShoulder,
    this.leftHip,
    this.rightHip,
    required this.imageSize,
    required this.shirtImage,
    required this.cameraLensDirection,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (leftShoulder == null || rightShoulder == null) return;

    // 1. Calculate Scale and Transforms
    double scaleX, scaleY;
    bool isRotated = false;
    if (Platform.isAndroid || Platform.isIOS) {
      isRotated = true;
      scaleX = size.width / imageSize.height;
      scaleY = size.height / imageSize.width;
    } else {
      scaleX = size.width / imageSize.width;
      scaleY = size.height / imageSize.height;
    }
    final double scale = math.max(scaleX, scaleY);

    // 2. Transform Landmarks to Screen Space
    Offset tLeftShoulder = _transformCoordinate(
      leftShoulder!.x,
      leftShoulder!.y,
      size,
      scale,
      isRotated,
    );
    Offset tRightShoulder = _transformCoordinate(
      rightShoulder!.x,
      rightShoulder!.y,
      size,
      scale,
      isRotated,
    );

    // Fallback if hips not found: Estimate them based on shoulders (rigid box)
    // Or just fail gracefully for now. Let's estimate to ensure drawing.
    Offset tLeftHip;
    Offset tRightHip;

    if (leftHip != null && rightHip != null) {
      tLeftHip = _transformCoordinate(
        leftHip!.x,
        leftHip!.y,
        size,
        scale,
        isRotated,
      );
      tRightHip = _transformCoordinate(
        rightHip!.x,
        rightHip!.y,
        size,
        scale,
        isRotated,
      );
    } else {
      // Synthesize hips approx 2.5x shoulder width down
      final dx = tRightShoulder.dx - tLeftShoulder.dx;
      final dy = tRightShoulder.dy - tLeftShoulder.dy;
      // Perpendicular vector
      final px = -dy;
      final py = dx;

      // Scale down (length)
      tLeftHip = tLeftShoulder + Offset(px, py) * 1.5;
      tRightHip = tRightShoulder + Offset(px, py) * 1.5;
    }

    // 3. Define the Mesh (Trapezoid for Shirt)
    // We want to overlay the shirt image onto these 4 points.
    // However, the landmarks are "inside" the body. The shirt extends OUTSIDE.
    // We need to expand the landmarks to get the Shirt Corners.

    // A. SHOULDER AXIS
    final shoulderCenter = (tLeftShoulder + tRightShoulder) / 2;
    // Current shoulder width
    final shoulderVec = tRightShoulder - tLeftShoulder;
    // Expand factor (width of shirt vs width of shoulders)
    // 2.6x means the shirt is 2.6x wider than the bone-to-bone distance.
    final shirtTopWidthVec = shoulderVec * 1.3; // Half-width factor from center

    // Top Left/Right Corners of Shirt
    // We also want to shift them UP (neckwards) logic.
    // The "Neck" is roughly at the Shoulder Center.
    // We want the top edge of the image to be above the shoulder line.

    // Heuristic: Up vector is perpendicular to shoulder vec.
    // Let's assume standard upright for simplicity of vector math, but rotation-aware is better.
    // Vector pointing "Down" body is roughly (HipCenter - ShoulderCenter).
    final hipCenter = (tLeftHip + tRightHip) / 2;
    final torsoVec = hipCenter - shoulderCenter;
    final torsoLen = torsoVec.distance;
    final upVec = -torsoVec / torsoLen; // Unit vector up

    // Top Offset: 15% of torso length upwards
    final topShift = upVec * (torsoLen * 0.15);

    final topLeft = shoulderCenter - shirtTopWidthVec + topShift;
    final topRight = shoulderCenter + shirtTopWidthVec + topShift;

    // B. HIP AXIS
    // We want the bottom of the shirt to follow the hip line.
    // Use hip center.
    // Use Shoulder vector direction for width at bottom if we want it to hang straight,
    // OR use the actual hip width if we want it to form-fit.
    // User wants "Adapt to torso". So let's use the actual Hip Width if available.

    Offset bottomWidthVec;
    if (leftHip != null && rightHip != null) {
      final hipVec = tRightHip - tLeftHip;
      // Hips are usually wider/narrower. Let's apply similar expansion.
      // But shirts hang loose usually.
      // Let's blend: 50% tracked hip width, 50% shoulder width (to prevent extreme hour-glass or pear shapes).
      // For a T-Shirt, usually bottom width ~ shoulder width.
      // Let's use tracked hip metric but clamped/influenced by shoulders.

      // Let's try direct hip tracking first for "form fit".
      bottomWidthVec = hipVec * 1.3;
    } else {
      bottomWidthVec = shirtTopWidthVec; // Rectangular
    }

    // Bottom Offset: Shift down below hips?
    // Usually T-shirts end below the hip bone.
    final bottomShift = -upVec * (torsoLen * 0.2); // 20% extension

    final bottomLeft = hipCenter - bottomWidthVec + bottomShift;
    final bottomRight = hipCenter + bottomWidthVec + bottomShift;

    // 4. Draw Vertices
    // Texture Coordinates (The whole image)
    final w = shirtImage.width.toDouble();
    final h = shirtImage.height.toDouble();

    final vertices = Vertices(
      VertexMode.triangleStrip,
      [
        topLeft, // 0
        topRight, // 1
        bottomLeft, // 2
        bottomRight, // 3
      ],
      textureCoordinates: [
        Offset(0, 0), // TL
        Offset(w, 0), // TR
        Offset(0, h), // BL
        Offset(w, h), // BR
      ],
    );

    final paint = Paint()
      ..shader = ImageShader(
        shirtImage,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity()
            .storage, // We rely on vertex mapping, not shader matrix
      );

    // Note: ImageShader usually requires a matrix to map image to screen rect.
    // But drawVertices allows explicit UV mapping.
    // However, Paint.shader is applied globally.
    // Correct approach for Flutter CustomPainter with Image + Vertices:
    // We essentially just need to setup the shader to provide the pixels.
    // The vertices map the 'textureCoordinates' (0..W, 0..H) to the geometric 'positions'.

    canvas.drawVertices(vertices, BlendMode.dstIn, paint);

    // FALLBACK / ALTERNATIVE IF SHADER IS TRICKY:
    // Actually, drawVertices allows a 'paint'. If paint has a shader (like ImageShader), it samples from it.
    // But standard way to draw an image mapped to interactions is slightly complex in Flutter 'Vertices'
    // without using 'triangles' and carefully managing indices.
    // Triangle Strip 0,1,2,3 -> Triangles (0,1,2) and (2,1,3).
    // This creates the quad.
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
            oldDelegate.leftHip != leftHip ||
            oldDelegate.rightHip != rightHip ||
            oldDelegate.shirtImage != shirtImage;
  }
}
```

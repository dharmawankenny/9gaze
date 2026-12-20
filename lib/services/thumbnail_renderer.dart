// Thumbnail renderer: crops a slot photo to square JPEGs.
//
// The crop matches GazeSlotImage: eye span fills the frame, then
// the stored pan, zoom, and rotation are applied. Decode and encode
// run in a worker isolate via the image package, so the UI isolate
// never touches the camera JPEG. Slot files are already upright,
// so this decode does not apply EXIF orientation.
//
// Sizing contract:
//   300 x 300 px — export crop.
//   192 x 192 px — gaze-detail grid preview.
//    32 x  32 px — home-screen list mosaic.
//
// All three sizes are square. Compact and vertical cells clip the
// square at display time.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Supported thumbnail sizes generated per slot image.
enum ThumbSize {
  /// 300 x 300 px — used in the export collage.
  px300(300),

  /// 192 x 192 px — used in the gaze-detail grid preview.
  px192(192),

  /// 32 x 32 px — used in the home-screen mosaic thumbnail.
  px32(32);

  const ThumbSize(this.pixels);

  /// Side length in pixels for this thumbnail size.
  final int pixels;
}

/// Parameters needed to re-apply a slot's transform when cropping.
///
/// All fields mirror the corresponding [GazeSlot] columns so the
/// renderer can be called without importing the full DB model.
class SlotTransformParams {
  const SlotTransformParams({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.translateX,
    required this.translateY,
    required this.scale,
    required this.rotation,
    this.eyeLeftX,
    this.eyeLeftY,
    this.eyeRightX,
    this.eyeRightY,
  });

  final int sourceWidth;
  final int sourceHeight;
  final double translateX;
  final double translateY;
  final double scale;
  final double rotation;
  final double? eyeLeftX;
  final double? eyeLeftY;
  final double? eyeRightX;
  final double? eyeRightY;
}

/// Three JPEG thumbnails produced from one source decode.
class ThumbSet {
  const ThumbSet({
    required this.px300,
    required this.px192,
    required this.px32,
  });

  final Uint8List px300;
  final Uint8List px192;
  final Uint8List px32;

  /// Bytes for [size].
  Uint8List operator [](ThumbSize size) {
    return switch (size) {
      ThumbSize.px300 => px300,
      ThumbSize.px192 => px192,
      ThumbSize.px32 => px32,
    };
  }
}

/// Crops [sourceBytes] once and returns all three thumbnail JPEGs.
///
/// Work happens in a background isolate.
Future<ThumbSet> renderThumbSet({
  required Uint8List sourceBytes,
  required SlotTransformParams params,
}) {
  return compute(_encodeThumbSet, (sourceBytes, params));
}

/// Renders one cropped JPEG at [size] x [size] pixels.
///
/// Prefer [renderThumbSet] when all three sizes are needed.
Future<Uint8List> renderThumbJpeg({
  required Uint8List sourceBytes,
  required SlotTransformParams params,
  required ThumbSize size,
}) async {
  final set = await renderThumbSet(sourceBytes: sourceBytes, params: params);
  return set[size];
}

/// Isolate entry: decode, crop at 300 px, then scale down.
ThumbSet _encodeThumbSet((Uint8List, SlotTransformParams) args) {
  final (bytes, params) = args;
  // Import already baked EXIF, so pixels match the stored norms.
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw StateError('Failed to decode the slot image.');
  }

  final cropped = _cropSquare(decoded, params, ThumbSize.px300.pixels);
  final mid = img.copyResize(
    cropped,
    width: ThumbSize.px192.pixels,
    height: ThumbSize.px192.pixels,
    interpolation: img.Interpolation.linear,
  );
  final small = img.copyResize(
    cropped,
    width: ThumbSize.px32.pixels,
    height: ThumbSize.px32.pixels,
    interpolation: img.Interpolation.linear,
  );

  return ThumbSet(
    px300: Uint8List.fromList(img.encodeJpg(cropped, quality: 90)),
    px192: Uint8List.fromList(img.encodeJpg(mid, quality: 90)),
    px32: Uint8List.fromList(img.encodeJpg(small, quality: 85)),
  );
}

/// Samples [src] into a square of side [px] using the slot transform.
///
/// Forward map, matching the on-screen canvas:
/// frame = rotate(scale(source - anchor)) + center.
/// This walks the frame and samples the inverse.
img.Image _cropSquare(img.Image src, SlotTransformParams params, int px) {
  final out = img.Image(width: px, height: px, numChannels: 3);
  final sw = src.width.toDouble();
  final sh = src.height.toDouble();
  final side = px.toDouble();

  final hasEyes =
      params.eyeLeftX != null &&
      params.eyeLeftY != null &&
      params.eyeRightX != null &&
      params.eyeRightY != null;

  double baseScale;
  if (hasEyes) {
    final elx = params.eyeLeftX! * sw;
    final ely = params.eyeLeftY! * sh;
    final erx = params.eyeRightX! * sw;
    final ery = params.eyeRightY! * sh;
    final span = math.sqrt(math.pow(erx - elx, 2) + math.pow(ery - ely, 2));
    baseScale = span > 0 ? side / span : math.max(side / sw, side / sh);
  } else {
    baseScale = math.max(side / sw, side / sh);
  }

  final totalScale = baseScale * params.scale;
  if (totalScale == 0) return out;

  final anchorX = params.translateX * sw;
  final anchorY = params.translateY * sh;
  final cosR = math.cos(-params.rotation);
  final sinR = math.sin(-params.rotation);
  final inv = 1 / totalScale;

  for (var y = 0; y < px; y++) {
    final fy = y + 0.5 - side / 2;
    for (var x = 0; x < px; x++) {
      final fx = x + 0.5 - side / 2;
      final rx = fx * cosR - fy * sinR;
      final ry = fx * sinR + fy * cosR;
      final sx = rx * inv + anchorX;
      final sy = ry * inv + anchorY;
      final ix = sx.floor();
      final iy = sy.floor();
      if (ix < 0 || iy < 0 || ix >= src.width || iy >= src.height) {
        continue;
      }
      final pixel = src.getPixel(ix, iy);
      out.setPixelRgb(x, y, pixel.r, pixel.g, pixel.b);
    }
  }
  return out;
}

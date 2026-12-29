import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';

/// A network image that is kept on the device and decoded no wider than a
/// phone screen needs, so large photos do not fill memory.
ImageProvider appImage(
  String url, {
  Map<String, String>? headers,
  int maxWidth = 1080,
}) => ResizeImage.resizeIfNeeded(
  maxWidth,
  null,
  CachedNetworkImageProvider(url, headers: headers),
);

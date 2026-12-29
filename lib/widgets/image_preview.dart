import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../constants/api_constants.dart';
import '../services/api_service.dart';
import '../utils/product_image_url.dart';

/// The bearer token, only for images served by our own API.
Map<String, String>? apiImageHeaders(String imageUrl) {
  final image = Uri.tryParse(imageUrl);
  final api = Uri.tryParse(ApiConstants.baseUrl);
  final token = ApiService.accessToken?.trim() ?? '';
  if (image == null ||
      api == null ||
      token.isEmpty ||
      image.scheme != api.scheme ||
      image.host != api.host ||
      image.port != api.port) {
    return null;
  }
  return {
    ApiConstants.authorizationHeader: '${ApiConstants.bearerPrefix} $token',
  };
}

/// Shows an image full screen with pinch to zoom.
Future<void> showImagePreview(
  BuildContext context,
  String imageUrl, {
  String title = '',
}) {
  final url = normalizeProductImageUrl(imageUrl);
  if (url == null) return Future.value();
  final bytes = productImageBytes(url);
  const failed = Text(
    'Unable to load this image.',
    style: TextStyle(color: Colors.white),
  );
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(title),
        ),
        body: InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: bytes != null
                ? Image.memory(bytes, errorBuilder: (_, _, _) => failed)
                : CachedNetworkImage(
                    imageUrl: url,
                    httpHeaders: apiImageHeaders(url),
                    placeholder: (_, _) => const CircularProgressIndicator(),
                    errorWidget: (_, _, _) => failed,
                  ),
          ),
        ),
      ),
    ),
  );
}

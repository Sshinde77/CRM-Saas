import 'package:flutter/material.dart';

import '../services/api_service.dart';

/// Loading that shows saved data first and refreshes it in place.
///
/// The spinner appears only when there is nothing to show for the current
/// view. A reload of the view already on screen keeps it there, also when the
/// reload fails.
mixin SavedFirst<T extends StatefulWidget> on State<T> {
  String? _shownView;
  int _savedFirstRequest = 0;

  Future<void> loadSavedFirst<D>({
    // Identifies what is on screen: filters, search text and page.
    required String view,
    required Future<D> Function() fetch,
    // The callbacks below run inside setState.
    required void Function(D data) show,
    required void Function(bool loading) loading,
    required void Function(Object? error) failed,
  }) async {
    final request = ++_savedFirstRequest;
    bool outdated() => !mounted || request != _savedFirstRequest;

    void display(D data) => setState(() {
      show(data);
      loading(false);
      failed(null);
      _shownView = view;
    });

    if (_shownView != view) {
      setState(() {
        loading(true);
        failed(null);
      });
      final saved = await ApiService.peek(fetch);
      if (outdated() || !mounted) return;
      if (saved != null) display(saved);
    }

    try {
      final data = await fetch();
      if (outdated() || !mounted) return;
      display(data);
    } catch (error) {
      if (outdated() || !mounted) return;
      if (_shownView != view) {
        setState(() {
          loading(false);
          failed(error);
        });
        return;
      }
      setState(() => loading(false));
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not refresh. Showing saved data.'),
          ),
        );
    }
  }
}

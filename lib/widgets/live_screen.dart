import 'dart:async';
import 'package:flutter/material.dart';

final appPages = RouteObserver<PageRoute<dynamic>>();
mixin LiveScreen<T extends StatefulWidget> on State<T> implements RouteAware {
  PageRoute<dynamic>? _page;
  Timer? _timer;
  late final AppLifecycleListener _life;
  bool _updating = false;
  bool get visible;
  Future<void> reloadVisible();
  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _update);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _update());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _page) {
      appPages.unsubscribe(this);
      _page = route;
      appPages.subscribe(this, route);
    }
  }

  Future<void> _update() async {
    if (!mounted ||
        _updating ||
        !visible ||
        _page?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    _updating = true;
    try {
      await reloadVisible();
    } catch (_) {
      /* request error is displayed by the screen */
    } finally {
      _updating = false;
    }
  }

  @override
  void didPopNext() => WidgetsBinding.instance.addPostFrameCallback((_) {
    _update();
  });
  @override
  void didPop() {}
  @override
  void didPush() {}
  @override
  void didPushNext() {}
  @override
  void dispose() {
    appPages.unsubscribe(this);
    _life.dispose();
    _timer?.cancel();
    super.dispose();
  }
}

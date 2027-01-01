// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:simcrux/core/router/app_router.dart';

void main() {
  group('appRouterProvider', () {
    test('initialLocation is / (the workspace screen)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Reading the provider builds the router; pre-routerDelegate
      // initialization the runtime URI is empty, but the configured
      // initial location is observable via the route table's first
      // top-level entry.
      final router = container.read(appRouterProvider);
      final firstTopLevel = router.configuration.routes
          .whereType<GoRoute>()
          .first;
      expect(firstTopLevel.path, '/');
      expect(firstTopLevel.name, 'workspace');
    });

    test('route table contains the workspace-era named routes', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final router = container.read(appRouterProvider);
      final names = <String>{};
      void collect(List<RouteBase> routes) {
        for (final route in routes) {
          if (route is GoRoute && route.name != null) {
            names.add(route.name!);
          }
          collect(route.routes);
        }
      }

      collect(router.configuration.routes);
      // `project` is retired (workspace now owns the project landing);
      // `welcome` was the legacy Welcome screen, replaced by
      // `workspace`. `run` and `testDetail` were placeholder stubs that
      // nothing navigated to; the web build is router-less.
      expect(names, <String>{'workspace', 'settings'});
      expect(names.contains('run'), isFalse);
      expect(names.contains('testDetail'), isFalse);
      expect(names.contains('welcome'), isFalse);
      expect(names.contains('project'), isFalse);
    });

    test('the retired run and test-detail URLs match no route', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final router = container.read(appRouterProvider);
      for (final location in <String>[
        '/projects/demo/runs/run-1',
        '/projects/demo/runs/run-1/tests/t-1',
      ]) {
        final match = router.configuration.findMatch(Uri.parse(location));
        expect(
          match.matches.any((m) {
            final route = m.route;
            return route is GoRoute && route.name != null;
          }),
          isFalse,
          reason: location,
        );
      }
    });
  });
}

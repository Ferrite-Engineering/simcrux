// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:simcrux/features/settings/screens/settings_screen.dart';
import 'package:simcrux/features/workspace/screens/workspace_screen.dart';

/// Root [ScaffoldMessengerState] key. Held outside the widget tree so
/// app-lifecycle callbacks (workspace hydration, missing-file recovery) can
/// surface snackbars without owning a [BuildContext]. Wired into
/// [MaterialApp.router]'s `scaffoldMessengerKey`.
final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>(debugLabel: 'simcrux_root_messenger');

/// Application route table.
///
/// Layout:
///
/// - `/` — `WorkspaceScreen` hosting `crux.PaneHost<SimcruxTabPayload>`
///   (workspace empty-canvas state when no tabs are open; the
///   per-tab regression dashboard scaffold once tabs land).
/// - `/settings` — Settings screen.
///
/// The former `/projects/:projectId/runs/:runId` and `…/tests/:testId`
/// placeholder routes are gone: the desktop app never navigated to them,
/// and the web build has its own router-less `SimcruxWebApp` (a single
/// dashboard, no URL paths), so nothing reached them.
final Provider<GoRouter> appRouterProvider = Provider<GoRouter>(
  (ref) => GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        name: 'workspace',
        builder: (context, state) => const WorkspaceScreen(),
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        builder: (context, state) => const SettingsScreen(),
      ),
    ],
  ),
);

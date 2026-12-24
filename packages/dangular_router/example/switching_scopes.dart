// Supervisor-switched independent routers via SwitchingRouter:
// separate GuestRouter & MemberRouter instances behind one NavigationRouterDelegate
// and RouterHistoryStore, with pending deep-link replay across login.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:fp_path/fp_path.dart';

/// Custom event available only inside [MemberRouter].
final class OpenMemberProfileEvent extends RouterEvent
    with CompletableEventMixin {
  /// Creates an [OpenMemberProfileEvent] for [memberId].
  OpenMemberProfileEvent(this.memberId);

  /// Target member identifier.
  final String memberId;
}

final class _OpenMemberProfileCommand
    extends Command<RouterState, OpenMemberProfileEvent> {
  const _OpenMemberProfileCommand();

  @override
  void execute(CommandContext<RouterState, OpenMemberProfileEvent> context) {
    final id = context.event.memberId;
    context.emit(
      RouterState(
        stack: [
          ...context.currentState.stack,
          ScopedLabelRoute(
            id: 'profile-$id',
            label: 'Profile: $id',
            routePath: PatternPath.root.literal('profile').toCanonical(),
          ),
        ],
      ),
    );
  }
}

/// Zero-cost domain route key over [IdentityKey] for scoped guest/member pages.
extension type const ScopedRouteKey._(IdentityKey _raw) implements IdentityKey {
  /// Creates a [ScopedRouteKey] for [id].
  factory ScopedRouteKey(String id) =>
      ScopedRouteKey._(ValueIdentityKey<String>(id));
}

/// Generic page route displaying [label].
final class ScopedLabelRoute extends NavigationRoute {
  /// Creates a [ScopedLabelRoute].
  ScopedLabelRoute({
    required this.id,
    required this.label,
    required this.routePath,
  });

  /// Route identity key.
  final String id;

  /// Visible route label.
  final String label;

  /// Canonical URL path.
  final CanonicalPath<Object?> routePath;

  @override
  ScopedRouteKey get key => ScopedRouteKey(id);

  @override
  CanonicalPath<Object?> get path => routePath;

  @override
  PatternPath<Object?> get patternPath => routePath.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: routePath,
    patternPath: patternPath,
    patternPathName: id,
    child: Scaffold(
      appBar: AppBar(title: Text(id)),
      body: Center(child: Text(label)),
    ),
  );
}

final class _AllowProceedResolver implements RouteResolver<String> {
  const _AllowProceedResolver();

  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required String entryType,
    required RouteStackMutationType mutationType,
  }) => switch (parseResult) {
    RouteParseSuccess(:final routes) => RouteResolveProceed(
      routes,
      mutationType,
    ),
    RouteParseFailure() => const RouteResolveRejected('unmatched'),
  };
}

/// Guest-only [RouterStateMachine] owning public login and welcome routes.
final class GuestRouter extends RouterStateMachine {
  /// Creates an uninitialized [GuestRouter].
  GuestRouter()
    : super(
        initialRoutes: [
          ScopedLabelRoute(
            id: 'guest-home',
            label: 'Guest: Signed Out',
            routePath: PatternPath.root.literal('login').toCanonical(),
          ),
        ],
        parser: PatternRouteParser([
          RouteDefinition<()>(
            pattern: PatternPath.root.literal('login'),
            name: 'guest.login',
            builder: (p) => [
              ScopedLabelRoute(
                id: 'guest-login',
                label: 'Guest Login Form',
                routePath: p,
              ),
            ],
          ),
        ]),
        resolver: const _AllowProceedResolver(),
      );
}

/// Authenticated [RouterStateMachine] owning member routes and commands.
final class MemberRouter extends RouterStateMachine {
  /// Creates an uninitialized [MemberRouter] for [userName].
  MemberRouter(this.userName)
    : super(
        initialRoutes: [
          ScopedLabelRoute(
            id: 'member-home',
            label: 'Member: $userName',
            routePath: PatternPath.root.literal('feed').toCanonical(),
          ),
        ],
        parser: PatternRouteParser([
          RouteDefinition<()>(
            pattern: PatternPath.root.literal('inbox'),
            name: 'member.inbox',
            builder: (p) => [
              ScopedLabelRoute(
                id: 'member-inbox',
                label: 'Inbox for $userName',
                routePath: p,
              ),
            ],
          ),
        ]),
        resolver: const _AllowProceedResolver(),
        extraCommands: const [_OpenMemberProfileCommand()],
      );

  /// Signed-in user label.
  final String userName;
}

/// Coordinates switching between [guestRouter] and disposable [MemberRouter]
/// instances through one stable [SwitchingRouter].
final class ScopeSupervisorRuntime {
  ScopeSupervisorRuntime._({
    required this.guestRouter,
    required this.switchingRouter,
    required this.historyStore,
    required this.delegate,
  });

  /// Reusable guest-scope router.
  final GuestRouter guestRouter;

  /// Stable router proxy exposed to [delegate] and [historyStore].
  final SwitchingRouter switchingRouter;

  /// Single history store recording across scope switches.
  final RouterHistoryStore historyStore;

  /// Stable Flutter delegate mounted once at app startup.
  final NavigationRouterDelegate delegate;

  MemberRouter? _memberRouter;
  Uri? _pendingMemberUri;

  /// Active authenticated router, or `null` when signed out.
  MemberRouter? get activeMemberRouter => _memberRouter;

  /// Queued pre-login URI replayed automatically after [signIn].
  Uri? get pendingMemberUri => _pendingMemberUri;

  /// Creates and initializes a [ScopeSupervisorRuntime] starting on
  /// [GuestRouter].
  static Future<ScopeSupervisorRuntime> create() async {
    final guestRouter = GuestRouter();
    await guestRouter.init();

    final switchingRouter = SwitchingRouter(
      initialRouter: guestRouter,
      initialScopeId: 'guest',
    );
    final historyStore = RouterHistoryStore(switchingRouter, maxEntries: 12);
    final delegate = NavigationRouterDelegate(router: switchingRouter);

    return ScopeSupervisorRuntime._(
      guestRouter: guestRouter,
      switchingRouter: switchingRouter,
      historyStore: historyStore,
      delegate: delegate,
    );
  }

  /// Handles an inbound URI, deferring member-only deep links until [signIn].
  Future<void> handleDeepLink(Uri uri) async {
    final member = _memberRouter;
    if (member != null) {
      await switchingRouter.addCompletable(
        ResolveRawPathRouterEvent(
          uri,
          entryType: 'deepLink',
          mutationType: RouteStackMutationType.push,
        ),
      );
      return;
    }
    if (uri.path == '/inbox') {
      _pendingMemberUri = uri;
      return;
    }
    await switchingRouter.addCompletable(
      ResolveRawPathRouterEvent(
        uri,
        entryType: 'deepLink',
        mutationType: RouteStackMutationType.push,
      ),
    );
  }

  /// Initializes a fresh [MemberRouter], switches [switchingRouter] with a
  /// scoped [RoutePageDecorator], and replays any pending pre-login URI.
  Future<MemberRouter> signIn(String userName) async {
    await signOut();
    final member = MemberRouter(userName);
    await member.init();
    _memberRouter = member;
    switchingRouter.switchRouter(
      member,
      scopeId: 'member:$userName',
      pageDecorator: (route, page) {
        if (page is RouterMaterialPage<dynamic>) {
          return page.withChild(
            Banner(
              message: userName.toUpperCase(),
              location: BannerLocation.topEnd,
              child: page.child,
            ),
          );
        }
        return page;
      },
    );
    final pending = _pendingMemberUri;
    _pendingMemberUri = null;
    if (pending != null) {
      await switchingRouter.addCompletable(
        ResolveRawPathRouterEvent(
          pending,
          entryType: 'deepLink',
          mutationType: RouteStackMutationType.push,
        ),
      );
    }
    return member;
  }

  /// Switches back to [guestRouter] and disposes any active [MemberRouter].
  Future<void> signOut() async {
    final member = _memberRouter;
    if (member == null) return;
    _memberRouter = null;
    switchingRouter.switchRouter(guestRouter, scopeId: 'guest');
    await member.dispose();
  }

  /// Releases all routers, history store, and delegate.
  Future<void> dispose() async {
    await signOut();
    historyStore.dispose();
    delegate.dispose();
    await switchingRouter.dispose();
    await guestRouter.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await ScopeSupervisorRuntime.create();
  runApp(SwitchingScopesApp(runtime: runtime));
}

/// Root Flutter widget backed by a single [SwitchingRouter] delegate.
final class SwitchingScopesApp extends StatelessWidget {
  /// Creates a [SwitchingScopesApp].
  const SwitchingScopesApp({super.key, required this.runtime});

  /// Owning supervisor runtime.
  final ScopeSupervisorRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerDelegate: runtime.delegate,
    );
  }
}

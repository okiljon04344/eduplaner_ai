import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:toastification/toastification.dart';
import 'core/providers/locale_provider.dart';
import 'core/providers/theme_provider.dart';
import 'core/router/app_router.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'features/app_update/providers/app_update_provider.dart';
import 'features/app_update/widgets/app_update_dialog.dart';
import 'features/auth/models/user_model.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/onboarding/providers/onboarding_provider.dart';

/// Root widget for EduPlanner AI.
///
/// Watches [themeProvider] and [localeProvider], resolves the effective
/// [Brightness] (including the system value for [ThemeMode.system]), then:
///   1. Mutates [AppColors] static tokens via [AppColors.applyBrightness] so
///      every widget that reads those tokens picks up the new palette.
///   2. Keys [MaterialApp.router] with `ValueKey('${resolvedBrightness}_$locale')`
///      which forces a full subtree remount on theme or locale change — the
///      cheaper alternative to threading `Theme.of(context)` through ~370 call
///      sites.  GoRouter's navigation location is preserved across the remount;
///      in-progress scroll / animation / form state on the visible screen is not.
///
/// UZ: EduPlanner AI uchun ildiz vidjeti.
///
/// [themeProvider] va [localeProvider]ni kuzatadi, amaldagi [Brightness]ni
/// (shu jumladan [ThemeMode.system] uchun tizim qiymatini) aniqlaydi, so'ngra:
///   1. [AppColors.applyBrightness] orqali [AppColors] statik tokenlarini o'zgartiradi,
///      natijada ushbu tokenlarni o'qiydigan har bir vidjet yangi palitrani qabul qiladi.
///   2. [MaterialApp.router]ni `ValueKey('${resolvedBrightness}_$locale')` bilan kalitlaydi,
///      bu mavzu yoki lokal o'zgarganda to'liq daraxt ostini qayta o'rnatishga (remount) majbur qiladi —
///      bu ~370 ta chaqiruv joyi orqali `Theme.of(context)`ni uzatishning arzonroq alternativasi.
///      GoRouter navigatsiya joylashuvi qayta o'rnatishda saqlanadi; ko'rinadigan ekrandagi
///      bajarilayotgan siljitish / animatsiya / forma holati saqlanmaydi.
class EduPlannerApp extends ConsumerStatefulWidget {
  const EduPlannerApp({super.key});

  @override
  ConsumerState<EduPlannerApp> createState() => _EduPlannerAppState();
}

class _EduPlannerAppState extends ConsumerState<EduPlannerApp>
    with WidgetsBindingObserver {
  Timer? _updateTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.pendingRoute.addListener(_handlePendingRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handlePendingRoute();
      ref.read(appUpdateProvider.notifier).checkForUpdate();
    });
    _updateTimer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => ref.read(appUpdateProvider.notifier).checkForUpdate(),
    );
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    NotificationService.pendingRoute.removeListener(_handlePendingRoute);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(appUpdateProvider.notifier).checkForUpdate();
    }
  }

  void _handlePendingRoute() {
    final route = NotificationService.pendingRoute.value;
    if (route == null) return;
    if (!NotificationService.isAllowedRoute(route)) {
      NotificationService.pendingRoute.value = null;
      return;
    }
    final user = ref.read(authStateProvider).valueOrNull;
    if (user != null) {
      NotificationService.pendingRoute.value = null;
      ref.read(routerProvider).go(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<UserModel?>>(authStateProvider, (prev, next) {
      if (next.valueOrNull != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _handlePendingRoute());
      }
    });

    final themeMode = ref.watch(themeProvider);
    final locale = ref.watch(localeProvider);
    final resolvedBrightness = switch (themeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    AppColors.applyBrightness(resolvedBrightness);

    // Use only the primary language subtag for MaterialApp locale so standard
    // Material widgets (date pickers, etc.) resolve their own localizations.
    // The full locale code (e.g. 'zh_TW') is still passed to AppStrings
    // separately so we can serve the correct JSON translation file.
    // UZ: MaterialApp lokali uchun faqat asosiy til subtégidan foydalaning, shunda standart
    // Material vidjetlari (sana tanlagichlar va boshqalar) o'z mahalliylashtirishlarini aniqlaydi.
    // To'liq lokal kodi (masalan, 'zh_TW') to'g'ri JSON tarjima faylini taqdim etishimiz uchun
    // hali ham AppStrings'ga alohida uzatiladi.
    final flutterLocale = Locale(locale.split('_').first);

    // Until auth/onboarding are known, paint a splash over the router instead
    // of the routed page: no flash of Home (and no unauthenticated AI calls
    // from it). The router itself must exist from the first frame — swapping
    // in a plain MaterialApp first resets the browser URL to '/', which loses
    // web deep links such as /login/reset?oobCode=...
    // UZ: Autentifikatsiya/onboarding ma'lum bo'lmaguncha, marshrutlangan sahifa o'rniga router ustiga
    // splash chizing: Home sahifasining miltillashi bo'lmaydi (va undan autentifikatsiyadan o'tmagan
    // AI chaqiruvlari bo'lmaydi). Routerning o'zi birinchi freymdan mavjud bo'lishi kerak — avval oddiy
    // MaterialApp'ni almashtirish brauzer URL manzilini '/' ga qaytaradi, bu esa /login/reset?oobCode=...
    // kabi veb deep linklarini yo'qotadi.
    final authState = ref.watch(authStateProvider);
    final onboardingState = ref.watch(onboardingProvider);
    final booting = (authState.isLoading && !authState.hasValue) ||
        (onboardingState.isLoading && !onboardingState.hasValue);
    final router = ref.watch(routerProvider);

    return ToastificationWrapper(
      child: MaterialApp.router(
        key: ValueKey('${resolvedBrightness}_$locale'),
        title: 'EduPlanner AI',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: themeMode,
        routerConfig: router,
        builder: (context, child) => AppUpdateOverlayHost(
          suppress: booting,
          child: booting
              ? const _SplashScreen()
              : (child ?? const SizedBox.shrink()),
        ),
        debugShowCheckedModeBanner: false,
        locale: flutterLocale,
        supportedLocales: const [
          Locale('ja'), Locale('en'), Locale('zh'), Locale('ko'),
          Locale('vi'), Locale('th'), Locale('id'), Locale('ms'),
          Locale('hi'), Locale('ar'), Locale('es'), Locale('fr'),
          Locale('de'), Locale('pt'), Locale('ru'), Locale('it'),
          Locale('tr'), Locale('nl'), Locale('fil'), Locale('uz'),
        ],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
      ),
    );
  }
}

/// Shown while auth/onboarding state is still loading.
///
/// UZ: Autentifikatsiya/onboarding holati hali yuklanayotganda ko'rsatiladi.
class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.asset('assets/images/app_icon.png', width: 72, height: 72),
            ),
            const SizedBox(height: 24),
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(color: AppColors.primary, strokeWidth: 2.5),
            ),
          ],
        ),
      ),
    );
  }
}

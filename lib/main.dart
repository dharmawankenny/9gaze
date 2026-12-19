// Entry point for the 9Gaze Flutter application.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/screens/home/home_screen.dart';
import 'package:kensa_9gaze/services/image_storage.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_controller.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_scope.dart';

void main() async {
  // Preserve the native splash until Flutter signals ready.
  final binding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: binding);

  GoogleFonts.config.allowRuntimeFetching = false;
  _useAndroidPhotoPicker();
  await ImageStorage.warmDocsRoot();
  // Touch the shared database so the drift executor is
  // constructed eagerly; the actual SQLite file is still
  // opened lazily on the first query.
  appDatabase;

  runApp(const NineGazeApp());
}

/// Removes the native splash after the first frame is drawn.
///
/// Called once from [NineGazeApp] after [runApp] completes its
/// first build so the splash never flashes a blank frame.
void removeSplash() => FlutterNativeSplash.remove();

/// Selects gallery photos through the Android photo picker.
///
/// The picker hands back only the files the user chose, so the app
/// does not request access to the whole photo library.
void _useAndroidPhotoPicker() {
  final implementation = ImagePickerPlatform.instance;
  if (implementation is! ImagePickerAndroid) return;
  implementation.useAndroidPhotoPicker = true;
}

/// Root application widget that wires up the dark theme
/// and launches the home screen.
class NineGazeApp extends StatefulWidget {
  const NineGazeApp({super.key});

  @override
  State<NineGazeApp> createState() => _NineGazeAppState();
}

class _NineGazeAppState extends State<NineGazeApp> {
  late final OnboardingController _onboardingController;

  @override
  void initState() {
    super.initState();
    _onboardingController = OnboardingController(appDatabase);
    OnboardingController.ensureShowcaseRegistered();
  }

  @override
  void dispose() {
    _onboardingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingScope(
      controller: _onboardingController,
      child: MaterialApp(
        onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en'), Locale('id')],
        theme: AppTheme.darkTheme,
        home: const HomeScreen(),
      ),
    );
  }
}

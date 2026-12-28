import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/defaultPreferences.dart';
import 'package:budget/struct/importedDatabase.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:io';

/// The only way to replace the current database: checks the file, converts it if
/// it comes from a newer official app, and shows what was left out before
/// overwriting. Returns false if the user cancelled. Throws [ImportRejected].
Future<bool> checkAndOverwriteDB(BuildContext context, Uint8List bytes) async {
  final PreparedImport prepared = await prepareImportedDatabase(bytes,
      defaultSettings: await getDefaultPreferences());
  final ConversionReport? report = prepared.report;
  if (report != null) {
    final dynamic confirmed = await openPopup(
      context,
      icon: appStateSettings["outlinedIcons"]
          ? Icons.swap_horiz_outlined
          : Icons.swap_horiz_rounded,
      title: "Converted Official Cashew File",
      description: "Check what was copied and left out. "
          "Nothing has been replaced yet.",
      descriptionWidget: CodeBlock(text: report.toString()),
      barrierDismissible: false,
      onCancel: () => popRoute(context, false),
      onCancelLabel: "cancel".tr(),
      onSubmit: () => popRoute(context, true),
      onSubmitLabel: "import".tr(),
    );
    if (confirmed != true) return false;
  }
  await overwriteDefaultDB(prepared.bytes);
  return true;
}

void openImportRejectedPopup(BuildContext context, Object error) {
  openPopup(
    context,
    icon: appStateSettings["outlinedIcons"]
        ? Icons.warning_outlined
        : Icons.warning_rounded,
    title: "error-importing".tr(),
    description: "$error\n\nYour current data was not changed.",
    onSubmit: () => popRoute(context),
    onSubmitLabel: "ok".tr(),
  );
}

Future<String?> importDBFileFromDevice(BuildContext context) async {
  // Avoid using a file filter: PlatformException(FilePicker, Unsupported filter....
  FilePickerResult? result = await FilePicker.platform.pickFiles();
  if (result == null) {
    openSnackbar(SnackbarMessage(
      title: "error-importing".tr(),
      description: "no-file-selected".tr(),
      icon: appStateSettings["outlinedIcons"]
          ? Icons.warning_outlined
          : Icons.warning_rounded,
    ));
    return null;
  }

  String fileName = result.files.single.name;
  if (fileName.endsWith('.sql') == false &&
      fileName.endsWith('.sqlite') == false) {
    openSnackbar(SnackbarMessage(
      title: "import-warning".tr(),
      description: "import-warning-description".tr(),
      icon: appStateSettings["outlinedIcons"]
          ? Icons.warning_outlined
          : Icons.warning_rounded,
    ));
  }

  Uint8List fileBytes = kIsWeb
      ? result.files.single.bytes!
      : await File(result.files.single.path ?? "").readAsBytes();
  if (await checkAndOverwriteDB(context, fileBytes) == false) return null;
  await resetLanguageToSystem(context);
  await updateSettings("databaseJustImported", true,
      pagesNeedingRefresh: [], updateGlobalState: false);
  return result.files.single.name;
}

Future importDB(BuildContext context, {ignoreOverwriteWarning = false}) async {
  dynamic result = ignoreOverwriteWarning == true
      ? true
      : await openPopup(
          context,
          icon: appStateSettings["outlinedIcons"]
              ? Icons.warning_outlined
              : Icons.warning_rounded,
          title: "data-overwrite-warning".tr(),
          description: "data-overwrite-warning-description".tr(),
          onCancel: () {
            popRoute(context, false);
          },
          onCancelLabel: "cancel".tr(),
          onSubmit: () {
            popRoute(context, true);
          },
          onSubmitLabel: "ok".tr(),
        );
  if (result == true) {
    await openPopup(
      context,
      icon: appStateSettings["outlinedIcons"]
          ? Icons.file_open_outlined
          : Icons.file_open_rounded,
      title: "select-backup-file".tr(),
      description: "select-backup-file-description".tr(),
      onSubmit: () {
        popRoute(context);
      },
      onSubmitLabel: "ok".tr(),
    );
    await openLoadingPopupTryCatch(
      () async {
        return await importDBFileFromDevice(context);
      },
      onError: (error) => openImportRejectedPopup(context, error),
      onSuccess: (result) {
        if (result != null)
          restartAppPopup(
            context,
            description: kIsWeb
                ? "refresh-required-to-load-backup".tr()
                : "restart-required-to-load-backup".tr(),
            // codeBlock: result.toString(),
          );
      },
    );
  }
}

class ImportDB extends StatelessWidget {
  const ImportDB({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsContainer(
      onTap: () async {
        await importDB(context);
      },
      title: "import-data-file".tr(),
      icon: appStateSettings["outlinedIcons"]
          ? Icons.download_outlined
          : Icons.download_rounded,
    );
  }
}

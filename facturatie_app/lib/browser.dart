import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart' as web_only;
import 'package:web/web.dart' as web;

import 'api.dart';

/// De officiële Google Identity Services-knop; een geslaagde login komt binnen via
/// `GoogleSignIn.onCurrentUserChanged`.
Widget renderGoogleButton() => web_only.renderButton();

/// Laat de browser het bestand opslaan.
void saveFile(DownloadedFile file) {
  final blob = web.Blob([file.bytes.toJS].toJS, web.BlobPropertyBag(type: file.contentType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = file.name
    ..style.display = 'none';
  web.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
}

/// Opent het bestand (een PDF) in een nieuw tabblad.
void openFile(DownloadedFile file) {
  final blob = web.Blob([file.bytes.toJS].toJS, web.BlobPropertyBag(type: file.contentType));
  web.window.open(web.URL.createObjectURL(blob), '_blank');
}

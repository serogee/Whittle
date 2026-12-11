import 'package:flutter/material.dart';

import '../design/design.dart';

/// Asks for a name in a sheet. Null when it is closed or left blank.
Future<String?> askName(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  TextCapitalization capitalization = TextCapitalization.none,
}) {
  var name = initial;
  void submit(BuildContext ctx) {
    final trimmed = name.trim();
    Navigator.of(ctx).pop(trimmed.isEmpty ? null : trimmed);
  }

  return showWBottomSheet<String>(
    context: context,
    title: title,
    scrollable: false,
    // The field keeps its own controller. The sheet returns the name before it
    // has closed, so one that is disposed then would still be in use.
    builder: (ctx) => TextFormField(
      initialValue: initial,
      autofocus: true,
      textCapitalization: capitalization,
      style: WType.body.copyWith(color: WColors.of(ctx).ink),
      decoration: InputDecoration(hintText: hint),
      onChanged: (v) => name = v,
      onFieldSubmitted: (_) => submit(ctx),
    ),
    footer: (ctx) => WButton.primary(
      label: 'Save',
      expand: true,
      onPressed: () => submit(ctx),
    ),
  );
}

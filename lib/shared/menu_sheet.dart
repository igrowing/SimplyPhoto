import 'package:flutter/material.dart';

/// Shows a list of choices from the lower edge: a menu, or a tool's options.
Future<T?> showMenuSheet<T>(BuildContext context, {required List<Widget> children, String? title}) =>
    showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                  child: Text(title, style: Theme.of(context).textTheme.titleMedium),
                ),
              ...children,
            ],
          ),
        ),
      ),
    );

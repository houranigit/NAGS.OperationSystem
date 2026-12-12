import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/operations_api.dart';

class AndroidNotificationPermissionPrompt extends StatefulWidget {
  const AndroidNotificationPermissionPrompt({
    super.key,
    required this.api,
    required this.child,
  });

  final OperationsApi api;
  final Widget child;

  @override
  State<AndroidNotificationPermissionPrompt> createState() =>
      _AndroidNotificationPermissionPromptState();
}

class _AndroidNotificationPermissionPromptState
    extends State<AndroidNotificationPermissionPrompt> {
  static const _settings = MethodChannel('nags.operations/settings');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerPermission());
  }

  Future<void> _offerPermission() async {
    if (!mounted) return;
    final api = widget.api;
    if (!api.isActive) return;
    final account = {
      'origin': api.session.origin.toString(),
      'scope': api.ownerScope,
    };
    try {
      final offered = await _settings.invokeMethod<bool>(
        'shouldOfferNotificationPermission',
        account,
      );
      if (offered != true ||
          !mounted ||
          !api.isActive ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }

      final arabic = Localizations.localeOf(context).languageCode == 'ar';
      final allow = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text(
            arabic ? 'السماح بتنبيهات الرحلات' : 'Allow flight alerts',
          ),
          content: Text(
            arabic
                ? 'تلقَّ إشعارات بتكليفات الرحلات وتحديثاتها عند إغلاق التطبيق.'
                : 'Get flight assignments and updates while the app is closed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(arabic ? 'لاحقًا' : 'Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(arabic ? 'سماح' : 'Allow'),
            ),
          ],
        ),
      );
      if (!mounted || !api.isActive) return;
      if (allow == true) {
        await _settings.invokeMethod<bool>('requestNotificationPermission');
      } else {
        await _settings.invokeMethod<bool>(
          'dismissNotificationPermissionOffer',
          account,
        );
      }
    } on MissingPluginException {
      // The workspace can still be used without the optional device bridge.
    } on PlatformException {
      // The Account action remains available if the introductory prompt fails.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

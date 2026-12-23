import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../l10n.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

enum _View { login, register }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.forCheckin = false});
  final bool forCheckin;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  var _view = _View.login;
  final _phone = TextEditingController();
  final _pin = TextEditingController();
  final _pinAgain = TextEditingController();
  final _name = TextEditingController();
  final _setupCode = TextEditingController();
  String _tag = '';

  Store get _store => context.read<Store>();

  @override
  void dispose() {
    for (final c in [_phone, _pin, _pinAgain, _name, _setupCode]) {
      c.dispose();
    }
    super.dispose();
  }

  void _checkPhoneAndPin() {
    if (_phone.text.replaceAll(RegExp(r'\D'), '').length < 10) throw ApiError(tr('Enter your 10-digit mobile number'));
    if (_pin.text.length != 6) throw ApiError(tr('PIN must be 6 digits'));
  }

  Future<void> _login() async {
    _checkPhoneAndPin();
    await _store.login(_phone.text, _pin.text);
  }

  Future<void> _register() async {
    if (_name.text.trim().length < 2) throw ApiError(tr('Enter your full name'));
    _checkPhoneAndPin();
    if (_pin.text != _pinAgain.text) throw ApiError(tr('The two PINs are different'));
    await _store.register({
      'name': _name.text,
      'phone': _phone.text,
      'pin': _pin.text,
      if (_tag.isNotEmpty) 'tag': _tag,
      if (_setupCode.text.isNotEmpty) 'setupCode': _setupCode.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.surface,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: PageWidth(
              width: 420,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const LanguagePicker(),
                const SizedBox(height: 16),
                Image.asset('assets/logo.png', height: _view == _View.register ? 110 : 190),
                const SizedBox(height: 16),
                Text(associationName,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 21, height: 1.25, fontWeight: FontWeight.w700, color: context.accent)),
                const SizedBox(height: 24),
                ...switch (_view) {
                  _View.login => _loginFields(),
                  _View.register => _registerFields(),
                },
              ]),
            ),
          ),
        ),
      );

  Widget _phoneField() => TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        decoration: InputDecoration(labelText: tr('Mobile number'), prefixText: '+91 ', prefixIcon: Icon(Icons.phone_outlined)),
      );

  List<Widget> _loginFields() => [
        if (widget.forCheckin) ...[
          Text(tr('Log in to mark your attendance.'), textAlign: TextAlign.center),
          const SizedBox(height: 16),
        ],
        _phoneField(),
        const SizedBox(height: 14),
        PinField(controller: _pin),
        const SizedBox(height: 20),
        ActionButton(label: tr('Log in'), onPressed: _login),
        const SizedBox(height: 12),
        OutlinedButton(
            onPressed: () => setState(() => _view = _View.register), child: Text(tr('New here? Register'))),
        const SizedBox(height: 16),
        Text(tr('Forgot your PIN? Ask an association admin to reset it.'),
            textAlign: TextAlign.center, style: TextStyle(color: context.muted)),
      ];

  List<Widget> _registerFields() => [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          maxLength: 80,
          decoration: InputDecoration(labelText: tr('Full name'), counterText: '', prefixIcon: Icon(Icons.person_outline)),
        ),
        const SizedBox(height: 14),
        _phoneField(),
        const SizedBox(height: 14),
        PinField(controller: _pin, label: tr('Choose a 6-digit PIN')),
        const SizedBox(height: 14),
        PinField(controller: _pinAgain, label: tr('Type the PIN again')),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: Text(_tag.isEmpty ? tr('Do you hold a post? (optional)') : _tag),
            subtitle: Text(tr('For example President or Treasurer')),
            onTap: () async {
              final tag = await askTag(context, title: tr('Your post'), current: _tag);
              if (tag != null && mounted) setState(() => _tag = tag);
            },
          ),
        ),
        if (context.watch<Store>().needsSetup) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _setupCode,
            obscureText: true,
            decoration: InputDecoration(
                labelText: tr('Setup code'),
                helperText: tr('Only for the first main admin. Others leave this empty.'),
                prefixIcon: Icon(Icons.key_outlined)),
          ),
        ],
        const SizedBox(height: 20),
        ActionButton(label: tr('Register'), onPressed: _register),
        TextButton(onPressed: () => setState(() => _view = _View.login), child: Text(tr('Already registered? Log in'))),
      ];
}

class ChangePinScreen extends StatefulWidget {
  const ChangePinScreen({super.key, this.forced = false});

  /// True after an admin reset the PIN: the member must choose their own.
  final bool forced;

  @override
  State<ChangePinScreen> createState() => _ChangePinScreenState();
}

class _ChangePinScreenState extends State<ChangePinScreen> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();

  @override
  void dispose() {
    for (final c in [_old, _new, _again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_new.text.length != 6) throw ApiError(tr('PIN must be 6 digits'));
    if (_new.text != _again.text) throw ApiError(tr('The two new PINs are different'));
    await context.read<Store>().changePin(_old.text, _new.text);
    if (!mounted) return;
    showMessage(context, tr('Your PIN was changed'));
    if (!widget.forced) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.forced ? tr('Choose your own PIN') : tr('Change PIN'))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: PageWidth(
            width: 420,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PinField(controller: _old, label: widget.forced ? tr('PIN given by the admin') : tr('Current PIN')),
              const SizedBox(height: 14),
              PinField(controller: _new, label: tr('New 6-digit PIN')),
              const SizedBox(height: 14),
              PinField(controller: _again, label: tr('Type the new PIN again')),
              const SizedBox(height: 20),
              ActionButton(label: tr('Save PIN'), onPressed: _save),
            ]),
          ),
        ),
      );
}

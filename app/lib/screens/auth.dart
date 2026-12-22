import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../config.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';

enum _View { login, register, waiting }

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
  Uint8List? _photo;

  Store get _store => context.read<Store>();

  @override
  void dispose() {
    for (final c in [_phone, _pin, _pinAgain, _name, _setupCode]) {
      c.dispose();
    }
    super.dispose();
  }

  void _checkPhoneAndPin() {
    if (_phone.text.replaceAll(RegExp(r'\D'), '').length < 10) throw ApiError('Enter your 10-digit mobile number');
    if (_pin.text.length != 6) throw ApiError('PIN must be 6 digits');
  }

  Future<void> _login() async {
    _checkPhoneAndPin();
    if (!await _store.login(_phone.text, _pin.text) && mounted) setState(() => _view = _View.waiting);
  }

  Future<void> _register() async {
    if (_name.text.trim().length < 2) throw ApiError('Enter your full name');
    _checkPhoneAndPin();
    if (_pin.text != _pinAgain.text) throw ApiError('The two PINs are different');
    final done = await _store.register({
      'name': _name.text,
      'phone': _phone.text,
      'pin': _pin.text,
      if (_tag.isNotEmpty) 'tag': _tag,
      if (_photo != null) 'photo': photoData(_photo!),
      if (_setupCode.text.isNotEmpty) 'setupCode': _setupCode.text.trim(),
    });
    if (!done && mounted) setState(() => _view = _View.waiting);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: PageWidth(
              width: 420,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SizedBox(height: 12),
                Image.asset('assets/logo.png', height: _view == _View.register ? 110 : 190),
                const SizedBox(height: 16),
                const Text(associationName,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 21, height: 1.25, fontWeight: FontWeight.w700, color: navy)),
                const SizedBox(height: 24),
                ...switch (_view) {
                  _View.login => _loginFields(),
                  _View.register => _registerFields(),
                  _View.waiting => _waiting(),
                },
              ]),
            ),
          ),
        ),
      );

  Widget _phoneField() => TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(labelText: 'Mobile number', prefixText: '+91 ', prefixIcon: Icon(Icons.phone_outlined)),
      );

  List<Widget> _loginFields() => [
        if (widget.forCheckin) ...[
          const Text('Log in to mark your attendance.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
        ],
        _phoneField(),
        const SizedBox(height: 14),
        PinField(controller: _pin),
        const SizedBox(height: 20),
        ActionButton(label: 'Log in', onPressed: _login),
        const SizedBox(height: 12),
        OutlinedButton(
            onPressed: () => setState(() => _view = _View.register), child: const Text('New here? Register')),
        const SizedBox(height: 16),
        const Text('Forgot your PIN? Ask an association admin to reset it.',
            textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
      ];

  List<Widget> _registerFields() => [
        Center(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              final photo = await pickPhoto(context);
              if (photo != null && mounted) setState(() => _photo = photo);
            },
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(children: [
                _photo != null
                    ? Avatar(name: '', bytes: _photo, radius: 44)
                    : const CircleAvatar(
                        radius: 44,
                        backgroundColor: Color(0xFFE3E8F6),
                        child: Icon(Icons.add_a_photo_outlined, color: navy, size: 30)),
                const SizedBox(height: 6),
                Text(_photo == null ? 'Add your photo (optional)' : 'Change photo'),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Full name', counterText: '', prefixIcon: Icon(Icons.person_outline)),
        ),
        const SizedBox(height: 14),
        _phoneField(),
        const SizedBox(height: 14),
        PinField(controller: _pin, label: 'Choose a 6-digit PIN'),
        const SizedBox(height: 14),
        PinField(controller: _pinAgain, label: 'Type the PIN again'),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: Text(_tag.isEmpty ? 'Do you hold a post? (optional)' : _tag),
            subtitle: const Text('For example President or Treasurer'),
            onTap: () async {
              final tag = await askTag(context, title: 'Your post', current: _tag);
              if (tag != null && mounted) setState(() => _tag = tag);
            },
          ),
        ),
        if (context.watch<Store>().needsSetup) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _setupCode,
            obscureText: true,
            decoration: const InputDecoration(
                labelText: 'Setup code',
                helperText: 'Only for the first main admin. Others leave this empty.',
                prefixIcon: Icon(Icons.key_outlined)),
          ),
        ],
        const SizedBox(height: 20),
        ActionButton(label: 'Register', onPressed: _register),
        TextButton(onPressed: () => setState(() => _view = _View.login), child: const Text('Already registered? Log in')),
      ];

  List<Widget> _waiting() => [
        const Icon(Icons.hourglass_top, size: 44, color: navy),
        const SizedBox(height: 12),
        const Text('Waiting for approval',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text(
            'An association admin will check that you are a member. After that you can log in with your mobile number and PIN.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16)),
        const SizedBox(height: 24),
        ActionButton(
          label: 'Check again',
          onPressed: () async {
            if (!await _store.login(_phone.text, _pin.text) && mounted) {
              showMessage(context, 'Not approved yet. Please try again later.');
            }
          },
        ),
        TextButton(onPressed: () => setState(() => _view = _View.login), child: const Text('Back to login')),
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
    if (_new.text.length != 6) throw ApiError('PIN must be 6 digits');
    if (_new.text != _again.text) throw ApiError('The two new PINs are different');
    await context.read<Store>().changePin(_old.text, _new.text);
    if (!mounted) return;
    showMessage(context, 'Your PIN was changed');
    if (!widget.forced) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.forced ? 'Choose your own PIN' : 'Change PIN')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: PageWidth(
            width: 420,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PinField(controller: _old, label: widget.forced ? 'PIN given by the admin' : 'Current PIN'),
              const SizedBox(height: 14),
              PinField(controller: _new, label: 'New 6-digit PIN'),
              const SizedBox(height: 14),
              PinField(controller: _again, label: 'Type the new PIN again'),
              const SizedBox(height: 20),
              ActionButton(label: 'Save PIN', onPressed: _save),
            ]),
          ),
        ),
      );
}

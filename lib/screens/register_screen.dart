import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class RegisterScreen extends StatefulWidget {
  final String token;
  const RegisterScreen({Key? key, required this.token}) : super(key: key);
  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  bool _loading = false;
  bool _isOpen = false;
  final TextEditingController _cashCtrl = TextEditingController(text: '100.00');
  final TextEditingController _cardCtrl = TextEditingController(text: '0.00');
  bool _showOpenForm = false;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer ${widget.token}',
    'Accept': 'application/json',
  };

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    setState(() {
      _loading = true;
    });
    final uri = Uri.parse('https://retail-pos.joopos.com/api/register/status');
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      setState(() {
        _isOpen = (body['is_open'] as bool?) ?? false;
        _showOpenForm = false;
      });
    }
    setState(() {
      _loading = false;
    });
  }

  Future<void> _openRegister() async {
    final ocash = double.tryParse(_cashCtrl.text.trim()) ?? 0.0;
    final ocard = double.tryParse(_cardCtrl.text.trim()) ?? 0.0;
    setState(() {
      _loading = true;
    });
    final uri = Uri.parse('https://retail-pos.joopos.com/api/register/open');
    final res = await http.post(
      uri,
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode({'ocash': ocash, 'ocard': ocard}),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      setState(() {
        _isOpen = true;
        _showOpenForm = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Register opened')));
        Navigator.of(context).pop();
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Open failed (${res.statusCode})')),
      );
    }
    setState(() {
      _loading = false;
    });
  }

  Future<void> _closeRegister() async {
    setState(() {
      _loading = true;
    });
    final uri = Uri.parse('https://retail-pos.joopos.com/api/register/close');
    final res = await http.post(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      setState(() {
        _isOpen = false;
        _showOpenForm = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Register closed')));
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Close failed (${res.statusCode})')),
      );
    }
    setState(() {
      _loading = false;
    });
  }

  @override
  void dispose() {
    _cashCtrl.dispose();
    _cardCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Register')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Status: ', style: TextStyle(fontSize: 16)),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: (_isOpen ? Colors.green : Colors.red).withOpacity(
                      0.15,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: (_isOpen ? Colors.green : Colors.red).withOpacity(
                        0.3,
                      ),
                    ),
                  ),
                  child: Text(
                    _isOpen ? 'Open' : 'Closed',
                    style: TextStyle(
                      color: _isOpen ? Colors.green : Colors.red,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: _loading ? null : _loadStatus,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_isOpen) ...[
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _loading ? null : _closeRegister,
                  child: _loading
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Close Register'),
                ),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _loading
                          ? null
                          : () =>
                                setState(() => _showOpenForm = !_showOpenForm),
                      child: Text(
                        _showOpenForm
                            ? 'Hide Opening Fields'
                            : 'Enter Opening Amounts',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _loading ? null : _openRegister,
                      child: _loading
                          ? const SizedBox(
                              height: 22,
                              width: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Open Register'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_showOpenForm) ...[
                TextField(
                  controller: _cashCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Opening Cash',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _cardCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Opening Card',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

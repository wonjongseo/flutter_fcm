import 'package:dio/dio.dart';
import 'package:fcm_test/main.dart';
import 'package:flutter/material.dart';
import 'call_screen.dart';

class DevicePickerScreen extends StatefulWidget {
  const DevicePickerScreen({super.key});

  @override
  State<DevicePickerScreen> createState() => _DevicePickerScreenState();
}

class _DevicePickerScreenState extends State<DevicePickerScreen> {
  final _dio = Dio();

  bool _loading = false;
  String? _error;

  /// deviceId -> voipToken (iOS 수신용)
  Map<String, dynamic> _voipByDeviceId = {};
  Map<String, dynamic> _fcmByDeviceId = {};

  @override
  void initState() {
    super.initState();
    _loadTokens();
  }

  Future<void> _loadTokens() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final resp = await _dio.get('${baseUrl}/tokens');

      // 서버 응답 예:
      // {
      //   ok: true,
      //   voipByDeviceId: { "dev1": "xxxx", "dev2": "yyyy" },
      //   fcmByDeviceId: {...}
      // }
      final data =
          resp.data is Map
              ? Map<String, dynamic>.from(resp.data)
              : <String, dynamic>{};
      final voip = data['voipByDeviceId'];
      final fcm = data['fcmByDeviceId'];

      if (voip is Map) {
        _voipByDeviceId = Map<String, dynamic>.from(voip);
      } else {
        _voipByDeviceId = {};
      }
      if (fcm is Map) {
        _fcmByDeviceId = Map<String, dynamic>.from(fcm);
      } else {
        _fcmByDeviceId = {};
      }
    } catch (e) {
      _error = 'Failed to load tokens: $e';
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _startCall(String calleeDeviceId) async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final resp = await _dio.post(
        '${baseUrl}/call/start',
        data: {
          "callerName": "Caller", // TODO: 로그인 유저명으로 바꾸기
          "calleeDeviceId": calleeDeviceId, // 대상 지정
        },
      );

      final data =
          resp.data is Map
              ? Map<String, dynamic>.from(resp.data)
              : <String, dynamic>{};
      final callId = (data['callId'] ?? '').toString();

      if (callId.isEmpty) {
        throw Exception('callId missing in response: $data');
      }

      // 발신자 모드로 CallScreen 진입
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CallScreen(callId: callId, isCaller: true),
        ),
      );
    } catch (e) {
      setState(() => _error = 'Failed to start call: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allDeviceIds = {..._voipByDeviceId.keys, ..._fcmByDeviceId.keys}.toList()
      ..sort((a, b) => a.compareTo(b));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Select device to call'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _loadTokens,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: _loadTokens,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
              : allDeviceIds.isEmpty
              ? const Center(
                child: Text(
                  'No device tokens registered yet.\n(Launch iOS/Android app first)',
                ),
              )
              : ListView.separated(
                itemCount: allDeviceIds.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final deviceId = allDeviceIds[index];
                  final hasVoip = _voipByDeviceId.containsKey(deviceId);
                  final hasFcm = _fcmByDeviceId.containsKey(deviceId);
                  final token = (hasVoip ? _voipByDeviceId[deviceId] : _fcmByDeviceId[deviceId])?.toString() ?? '';
                  final platformHint =
                      hasVoip ? 'iOS (VoIP)' : hasFcm ? 'Android/iOS (FCM)' : 'Unknown';

                  // 토큰은 길어서 앞/뒤만 보여주기
                  final shortToken =
                      token.length > 16
                          ? '${token.substring(0, 8)}...${token.substring(token.length - 8)}'
                          : token;

                  return ListTile(
                    title: Text(deviceId),
                    subtitle: Text('$platformHint\n$shortToken'),
                    isThreeLine: true,
                    trailing: ElevatedButton(
                      onPressed: _loading ? null : () => _startCall(deviceId),
                      child: const Text('Call'),
                    ),
                  );
                },
              ),
    );
  }
}

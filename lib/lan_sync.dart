import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'platform.dart';
import 'store.dart';

const _port = 47835;
const _period = Duration(minutes: 5);
const _timeout = Duration(seconds: 8);
const _codePinLength = 16;

ObjectMap _makeIdentity() {
  final pair = CryptoUtils.generateRSAKeyPair(keySize: 2048);
  final privateKey = pair.privateKey as RSAPrivateKey;
  final csr = X509Utils.generateRsaCsrPem(
    {'CN': 'Do It LAN'},
    privateKey,
    pair.publicKey as RSAPublicKey,
  );
  final cert = X509Utils.generateSelfSignedCertificate(
    privateKey,
    csr,
    3650,
    notBefore: DateTime.now().subtract(const Duration(days: 1)),
  );
  final der = base64Decode(
    cert
        .split(RegExp(r'[\r\n]+'))
        .where((line) => !line.startsWith('-'))
        .join(),
  );
  return {
    'certificate': cert,
    'key': CryptoUtils.encodeRSAPrivateKeyToPem(privateKey),
    'pin': sha256.convert(der).toString(),
  };
}

class LanSync extends ChangeNotifier {
  LanSync(this.store);

  final TodoStore store;
  HttpServer? _server;
  WebSocket? _socket;
  HttpClient? _client;
  Timer? _timer;
  Timer? _expiry;
  Timer? _pending;
  Future<void>? _startingHost;
  bool _connecting = false;
  bool _foreground = false;
  String? _token;
  String? _address;
  String? error;

  bool get connected => _socket != null;
  bool get busy => _pending != null;
  bool get connecting => _connecting;
  bool get automatic => store.setting<bool>('automaticSync') ?? false;
  ObjectMap? get _peer => store.setting<ObjectMap>('peer');
  bool get paired => _peer != null;
  String? get address => Platform.isWindows ? _address : _peer?['address'];
  DateTime? get lastSuccess =>
      DateTime.tryParse(store.setting<String>('lastSync') ?? '');

  String? get pairingCode {
    final token = _token;
    if (token == null) return null;
    final pin = store.setting<ObjectMap>('tlsIdentity')!['pin'] as String;
    final combined = pin.substring(0, _codePinLength) + token;
    return RegExp(r'.{4}')
        .allMatches(combined.toUpperCase())
        .map((part) => part[0])
        .join('-');
  }

  String? get pairingQr => _token == null || _address == null
      ? null
      : jsonEncode({
          'doit': 1,
          'address': _address,
          'token': _token,
          'pin': store.setting<ObjectMap>('tlsIdentity')!['pin'],
        });

  void start() {
    if (Platform.isWindows && paired) {
      unawaited(_host());
    } else if (Platform.isAndroid) {
      foreground(true);
    }
  }

  Future<void> _host() async {
    try {
      await (_startingHost ??= _listen());
    } catch (exception) {
      error = '无法开启局域网连接：$exception';
      notifyListeners();
    } finally {
      _startingHost = null;
    }
  }

  Future<void> _listen() async {
    if (_server != null) return;
    var identity = store.setting<ObjectMap>('tlsIdentity');
    if (identity == null) {
      identity = await compute((_) => _makeIdentity(), null);
      store.saveSetting('tlsIdentity', identity);
    }
    final credentials = identity!;
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(credentials['certificate']))
      ..usePrivateKeyBytes(utf8.encode(credentials['key']));
    final server = await HttpServer.bindSecure(
      InternetAddress.anyIPv4,
      _port,
      context,
    );
    _server = server;
    server.listen(_accept);
  }

  Future<void> openPairing() async {
    error = null;
    await _host();
    if (_server == null || paired) return;
    try {
      await updateHostAddress();
      if (_address == null) throw const SocketException('电脑没有可用的有线或 Wi-Fi 地址');
      _token = randomKey(6);
      _expiry?.cancel();
      _expiry = Timer(_period, () {
        _token = null;
        notifyListeners();
      });
    } catch (exception) {
      error = '无法取得电脑地址：$exception';
    }
    notifyListeners();
  }

  Future<void> updateHostAddress() async {
    final address = await platform.invokeMethod<String>('lanAddress');
    if (_address != address) {
      _address = address;
      notifyListeners();
    }
  }

  Future<void> _accept(HttpRequest request) async {
    if (request.uri.path != '/doit/v1' ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    try {
      final socket = await WebSocketTransformer.upgrade(request);
      _authenticateIncoming(socket);
    } catch (_) {
      // A client may disconnect while upgrading the connection.
    }
  }

  void _authenticateIncoming(WebSocket socket) {
    final watchdog = Timer(_timeout, () => unawaited(socket.close()));
    socket.listen(
      (event) {
        try {
          final message = jsonDecode(event as String) as ObjectMap;
          if (identical(_socket, socket)) {
            _receiveMessage(socket, message);
            return;
          }
          final peer = _peer;
          final id = message['device'] as String;
          final credential = message['credential'] as String;
          final isPairing =
              peer == null && _token != null && credential == _token;
          final isKnown =
              peer != null && peer['id'] == id && peer['secret'] == credential;
          if (message['type'] != 'hello' || (!isPairing && !isKnown)) {
            _send(socket, {'type': 'denied'});
            unawaited(socket.close());
            return;
          }
          final secret = isPairing ? randomKey(32) : peer!['secret'] as String;
          if (isPairing) {
            _token = null;
            _expiry?.cancel();
            store.saveSetting('peer', {'id': id, 'secret': secret});
          }
          watchdog.cancel();
          _socket?.close();
          _socket = socket;
          socket.pingInterval = const Duration(seconds: 25);
          _send(socket, {
            'type': 'welcome',
            'device': store.device,
            'secret': secret,
          });
          error = null;
          notifyListeners();
        } catch (_) {
          unawaited(socket.close());
        }
      },
      onDone: () {
        watchdog.cancel();
        _lost(socket);
      },
      onError: (Object _) => _lost(socket),
    );
  }

  Future<void> pairManual(String address, String code) async {
    final clean = code.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^[a-f0-9]{28}$').hasMatch(clean)) {
      error = '请完整输入电脑显示的配对码';
      notifyListeners();
      return;
    }
    await _connect(
      address.trim(),
      clean.substring(0, _codePinLength),
      clean.substring(_codePinLength),
    );
  }

  Future<void> pairQr(String text) async {
    try {
      final qr = jsonDecode(text) as ObjectMap;
      if (qr['doit'] != 1) throw const FormatException();
      await _connect(qr['address'], qr['pin'], qr['token']);
    } on FormatException {
      error = '请扫描 Do It 电脑端显示的配对二维码';
      notifyListeners();
    } on TypeError {
      error = '二维码内容不完整，请重新扫码';
      notifyListeners();
    }
  }

  Future<void> reconnect([String? newAddress]) async {
    final peer = _peer;
    if (peer == null || !Platform.isAndroid) return;
    await _connect(
      newAddress?.trim() ?? peer['address'],
      peer['pin'],
      peer['secret'],
    );
  }

  Future<void> _connect(String address, String pin, String credential) async {
    if (_connecting || connected) return;
    final ip = InternetAddress.tryParse(address);
    if (ip == null || ip.type != InternetAddressType.IPv4) {
      error = '请输入电脑显示的 IPv4 地址';
      notifyListeners();
      return;
    }
    _connecting = true;
    error = null;
    notifyListeners();
    WebSocket? socket;
    var exactPin = pin;
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = _timeout
      ..badCertificateCallback = (certificate, host, port) {
        final actual = sha256.convert(certificate.der).toString();
        if (!actual.startsWith(pin)) return false;
        exactPin = actual;
        return true;
      };
    _client = client;
    try {
      socket = await WebSocket.connect(
        'wss://$address:$_port/doit/v1',
        customClient: client,
      ).timeout(_timeout);
      final connection = socket;
      final auth = Completer<void>();
      _send(connection, {
        'type': 'hello',
        'device': store.device,
        'credential': credential,
      });
      connection.listen(
        (event) {
          try {
            final message = jsonDecode(event as String) as ObjectMap;
            if (auth.isCompleted) {
              if (identical(_socket, connection))
                _receiveMessage(connection, message);
              return;
            }
            if (message['type'] != 'welcome') {
              auth.completeError(const FormatException('配对码已过期，或电脑已解除配对'));
              return;
            }
            final id = message['device'] as String;
            if (_peer != null && _peer!['id'] != id)
              throw const FormatException('电脑身份已变更');
            store.saveSetting('peer', {
              'id': id,
              'secret': message['secret'] as String,
              'address': address,
              'pin': exactPin,
            });
            _socket = connection;
            connection.pingInterval = const Duration(seconds: 25);
            auth.complete();
          } catch (exception) {
            if (!auth.isCompleted) auth.completeError(exception);
            unawaited(connection.close());
          }
        },
        onDone: () {
          if (!auth.isCompleted)
            auth.completeError(const SocketException('电脑关闭了连接'));
          _lost(connection);
        },
        onError: (Object exception) {
          if (!auth.isCompleted) auth.completeError(exception);
          _lost(connection);
        },
      );
      await auth.future.timeout(_timeout);
    } catch (exception) {
      await socket?.close();
      client.close(force: true);
      error = exception is FormatException
          ? exception.message
          : '连接失败。请确认同一局域网、电脑已开启以及地址正确。';
    } finally {
      _connecting = false;
      notifyListeners();
    }
  }

  void _send(WebSocket socket, ObjectMap message) =>
      socket.add(jsonEncode(message));

  void _receiveMessage(WebSocket socket, ObjectMap message) {
    final peer = _peer!['id'] as String;
    switch (message['type']) {
      case 'refresh':
        if (Platform.isAndroid && !busy) _requestExchange(socket);
      case 'probe':
        if (!Platform.isWindows) return;
        _markBusy();
        _send(socket, {'type': 'ready', 'cursor': store.remoteCursor(peer)});
      case 'ready':
        if (!Platform.isAndroid || !busy) return;
        _send(socket, {
          'type': 'exchange',
          'cursor': store.remoteCursor(peer),
          'batch': store.changesAfter(message['cursor']),
        });
      case 'exchange':
        if (!Platform.isWindows) return;
        store.receive(peer, message['batch']);
        _send(socket, {
          'type': 'reply',
          'batch': store.changesAfter(message['cursor']),
        });
      case 'reply':
        if (!Platform.isAndroid) return;
        store.receive(peer, message['batch']);
        _send(socket, {'type': 'ack'});
        _finished();
      case 'ack':
        if (Platform.isWindows) _finished();
    }
  }

  void _requestExchange(WebSocket socket) {
    final peer = _peer!['id'] as String;
    _markBusy();
    _send(socket, {'type': 'probe', 'cursor': store.remoteCursor(peer)});
  }

  void _markBusy() {
    _pending?.cancel();
    error = null;
    _pending = Timer(_timeout, () {
      _pending = null;
      error = '同步超时，请再次刷新';
      notifyListeners();
    });
    notifyListeners();
  }

  void _finished() {
    _pending?.cancel();
    _pending = null;
    error = null;
    store.saveSetting('lastSync', DateTime.now().toIso8601String());
    notifyListeners();
  }

  Future<void> refresh() async {
    if (busy || !paired) return;
    if (!connected && Platform.isAndroid) await reconnect();
    final socket = _socket;
    if (socket == null || busy) return;
    if (Platform.isWindows) {
      _markBusy();
      _send(socket, {'type': 'refresh'});
    } else {
      _requestExchange(socket);
    }
  }

  void setAutomatic(bool value) {
    store.saveSetting('automaticSync', value);
    _schedule();
    notifyListeners();
  }

  void foreground(bool value) {
    if (!Platform.isAndroid || _foreground == value) return;
    _foreground = value;
    _schedule();
    if (value && paired) {
      unawaited(automatic ? refresh() : reconnect());
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_foreground && automatic) {
      _timer = Timer.periodic(_period, (_) => unawaited(refresh()));
    }
  }

  void _lost(WebSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _pending?.cancel();
    _pending = null;
    notifyListeners();
  }

  Future<void> unpair() async {
    final socket = _socket;
    _socket = null;
    _pending?.cancel();
    _pending = null;
    _token = null;
    _expiry?.cancel();
    store.saveSetting('peer', null);
    store.saveSetting('lastSync', null);
    await socket?.close();
    _client?.close(force: true);
    await _server?.close(force: true);
    _server = null;
    error = null;
    notifyListeners();
  }
}

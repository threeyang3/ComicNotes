part of 'cloud_account_panel.dart';

enum _Step {
  login,
  register,
  registerEmail,
  loginCode,
  reset,
  restore,
  sync,
  library,
  publishSettings,
  security,
  bind,
  revoke,
  delete;

  String? get purpose => switch (this) {
    registerEmail => 'register',
    loginCode => 'login',
    reset => 'reset',
    bind => 'bind',
    _ => null,
  };

  bool get destructive => this == delete || this == revoke;
}

enum _Input {
  username,
  password,
  repeat,
  invite,
  email,
  code,
  currentPassword,
  deletePassword;

  bool get secure => this != username && this != email;
}

String get _autoLibraryLabel => tr('自动同步书库与个人资料');
String get _autoLibraryHint => tr('开启后立即合并，之后应用在前台时定期同步。本机修改过偏好时会上传，否则采用云端偏好。');
String get _automatic => tr('自动同步阅读进度');
String get _signOut => tr('退出本机登录');
String get _remove => tr('删除账号…');
String get _disconnect => tr('退出此设备…');

String _deviceName(CloudDevice device) {
  final platform = switch (device.platform) {
    'macos' => 'macOS',
    'ios' => 'iOS',
    'windows' => 'Windows',
    'android' => 'Android',
    'linux' => 'Linux',
    _ => tr('未知设备'),
  };
  return device.current
      ? trf('{platform}（本机）', {'platform': platform})
      : platform;
}

String _deviceDates(CloudDevice device) {
  String local(int ms) => DateTime.fromMillisecondsSinceEpoch(
    ms,
  ).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
  return trf('登录于 {start}，有效期至 {end}', {
    'start': local(device.createdAt),
    'end': local(device.expiresAt),
  });
}

// Both presenters share the same transitions. The form never stores passwords,
// codes or invitations. Each submit must belong to the visible step.
class _AccountForm extends ChangeNotifier {
  _AccountForm(this.account) {
    _step = _resolveStep();
    account.addListener(_accountChanged);
  }

  final CloudAccount account;
  _Step _step = _Step.login;
  _Step get step => _step;
  CloudDevice? _target;
  String? _validation, _dismissedError, notice;
  // The service throttles the same address across all purposes, including
  // switching between login and password reset. Never persist this state.
  final _cooldowns = <String, Timer>{};
  Timer? _waiting;
  bool _closed = false;

  @override
  void dispose() {
    _closed = true;
    for (final timer in _cooldowns.values) {
      timer.cancel();
    }
    _cooldowns.clear();
    account.removeListener(_accountChanged);
    super.dispose();
  }

  _Step _resolveStep() {
    if (account.signedIn) {
      return switch (step) {
        _Step.security ||
        _Step.delete ||
        _Step.library ||
        _Step.publishSettings => step,
        _Step.bind => account.emailEnabled ? step : _Step.security,
        _Step.revoke =>
          account.devices.contains(_target) ? step : _Step.security,
        _ => _Step.sync,
      };
    }
    if (account.canRetryRestore) return _Step.restore;
    return switch (step) {
      _Step.register when account.inviteRequired => step,
      _Step.register when account.emailEnabled => _Step.registerEmail,
      _Step.registerEmail ||
      _Step.loginCode ||
      _Step.reset when account.emailEnabled => step,
      _ => _Step.login,
    };
  }

  void _accountChanged() {
    final next = _resolveStep();
    if (step != next) _show(next);
    if (account.busy) _dismissedError = null;
    notifyListeners();
  }

  void _show(_Step next, {CloudDevice? target}) {
    _waiting = null;
    _validation = notice = null;
    _step = next;
    _target = target;
  }

  String? get error =>
      _validation ?? (_dismissedError == account.error ? null : account.error);

  String get description => switch (step) {
    _Step.restore when !account.busy => tr(
      '暂时无法恢复登录。可以重试，或先退出本机登录，再使用其他账号。退出不会删除本机书库和阅读记录。',
    ),
    _Step.login ||
    _Step.restore => tr('登录后可在其他设备接续阅读。账号和进度由 Cloudflare 托管，默认手动同步。未登录也能离线阅读。'),
    _Step.register when account.emailEnabled => tr(
      '用户名不区分大小写。使用邀请码注册后，可在账号安全中绑定邮箱。',
    ),
    _Step.register => tr('用户名不区分大小写。请妥善保管密码，目前无法通过邮箱找回。'),
    _Step.registerEmail => tr('验证邮箱后，可用邮箱登录或找回密码。用户名不区分大小写。'),
    _Step.loginCode => tr('请输入已绑定的邮箱，使用邮件中的验证码登录。'),
    _Step.reset => tr('使用已绑定的邮箱重设密码。重设后，所有设备都需要重新登录。'),
    _Step.sync when account.libraryAvailable && account.needsLibraryConsent => tr(
      '书库同步新增 OPDS 服务地址和阅读记录，原自动同步已暂停。请在「同步书库与个人资料…」中重新开启。「立即同步」仍只同步进度，不上传书名和服务地址。',
    ),
    _Step.sync => tr(
      '「立即同步」和「自动同步阅读进度」只同步能匹配的版本进度，含 OPDS，不上传书名和服务地址。书库与个人资料可单独开启自动同步。',
    ),
    _Step.library || _Step.publishSettings => tr(
      '将本机书库与此账号双向合并，包括书名、书架、收藏、欲读、阅读历史和时长、在线收藏与历史、评分、短评、文字笔记、标签、书签及备注。还会同步章节、网页书签、生词、人工纠正、网盘账号标识与来源引用及自定义封面。含 OPDS 服务名称、目录地址和个人阅读记录，换设备后可能需要重新连接。请先更新参与同步的设备。资料存放在 Cloudflare，书库压缩后上限 3 MiB，封面共 24 MiB。笔记只传原页和选区等参数，不传笔记图片、私密作品、原件或登录凭据。首次同步上传本机偏好，之后默认采用云端阅读和外观偏好。',
    ),
    _Step.security => tr('查看已登录的设备。若发现陌生设备，可让它退出登录。'),
    _Step.bind => tr('请输入当前密码并验证新邮箱。绑定成功后，其他设备会退出登录。'),
    _Step.revoke => tr('此设备将退出登录，本地书库和阅读记录会保留。'),
    _Step.delete => tr(
      '账号及云端阅读进度、书库与个人资料将永久删除，所有设备都会退出登录。本机书库和阅读记录会保留。请重新输入密码确认。',
    ),
  };

  List<_Input> get inputs => switch (step) {
    _Step.login => const [_Input.username, _Input.password],
    _Step.register || _Step.registerEmail => [
      _Input.username,
      _Input.password,
      _Input.repeat,
      if (account.inviteRequired) _Input.invite,
      if (step == _Step.registerEmail) ...[_Input.email, _Input.code],
    ],
    _Step.loginCode => const [_Input.email, _Input.code],
    _Step.reset => const [
      _Input.email,
      _Input.code,
      _Input.password,
      _Input.repeat,
    ],
    _Step.bind => const [_Input.currentPassword, _Input.email, _Input.code],
    _Step.delete => const [_Input.deletePassword],
    _ => const [],
  };

  String label(_Input field) => switch (field) {
    _Input.username when step == _Step.login && account.emailEnabled => tr(
      '用户名或邮箱',
    ),
    _Input.username => tr('用户名'),
    _Input.password when step == _Step.reset => tr('新密码'),
    _Input.password || _Input.deletePassword => tr('密码'),
    _Input.currentPassword => tr('当前密码'),
    _Input.repeat => tr('确认密码'),
    _Input.invite => tr('一次性邀请码'),
    _Input.email => tr('邮箱'),
    _Input.code => tr('邮箱验证码'),
  };

  String? hint(_Input field) => switch (field) {
    _Input.username when step != _Step.login => tr('3 至 32 位，字母或数字开头'),
    _Input.password when step != _Step.login => tr('12 至 128 个字符'),
    _Input.invite => tr('粘贴 32 位邀请码'),
    _Input.code => tr('6 位数字'),
    _ => null,
  };

  String get submit => switch (step) {
    _Step.login || _Step.loginCode => tr('登录'),
    _Step.register || _Step.registerEmail => tr('注册并登录'),
    _Step.reset => tr('重设密码'),
    _Step.restore => tr('重试恢复登录'),
    _Step.sync => tr('立即同步'),
    _Step.library => tr('合并并采用云端偏好'),
    _Step.publishSettings => tr('合并并上传本机偏好'),
    _Step.security => tr('刷新设备'),
    _Step.bind => tr('确认绑定'),
    _Step.revoke => tr('确认退出'),
    _Step.delete => tr('永久删除账号'),
  };

  String? get secondary => switch (step) {
    _Step.login =>
      account.inviteRequired || account.emailEnabled ? tr('注册新账号') : null,
    _Step.bind ||
    _Step.revoke ||
    _Step.security ||
    _Step.library ||
    _Step.publishSettings => tr('返回'),
    _Step.delete => tr('取消删除'),
    _Step.sync || _Step.restore => _signOut,
    _ => tr('返回登录'),
  };

  String get secondaryId =>
      step == _Step.sync || step == _Step.restore ? 'signOut' : 'secondary';

  List<(_Step, String)> get links => switch (step) {
    _Step.login when account.emailEnabled => [
      (_Step.loginCode, tr('验证码登录')),
      (_Step.reset, tr('忘记密码？')),
    ],
    _Step.register when account.emailEnabled => [
      (_Step.registerEmail, tr('使用邮箱注册')),
    ],
    _Step.registerEmail when account.inviteRequired => [
      (_Step.register, tr('仅用邀请码注册')),
    ],
    _Step.sync => [
      if (account.libraryAvailable) (_Step.library, tr('同步书库与个人资料…')),
      (_Step.security, tr('账号安全与登录设备')),
    ],
    _Step.library => [(_Step.publishSettings, tr('改用本机偏好…'))],
    _Step.publishSettings => [(_Step.library, tr('改用云端偏好…'))],
    _Step.security when account.emailEnabled && account.devices.isNotEmpty => [
      (_Step.bind, account.email == null ? tr('绑定邮箱') : tr('更换邮箱')),
    ],
    _ => const [],
  };

  String get requestId => 'send-${step.name}';
  bool get canRequestCode => step.purpose != null && _waiting == null;
  String get requestLabel => _waiting == null ? tr('发送验证码') : tr('请稍后重发');
  List<CloudDevice> get devices => switch (step) {
    _Step.security => account.devices,
    _Step.revoke => [_target!],
    _ => const [],
  };

  static final _username = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{2,31}$');
  static final _invite = RegExp(r'^[a-fA-F0-9]{32}$');
  static final _code = RegExp(r'^\d{6}$');

  Future<void> handle(String id, [Object? value]) async {
    if (_closed || account.busy) return;
    if (id == requestId && !canRequestCode) return;
    _validation = _dismissedError = notice = null;
    await _dispatch(id, value);
    if (!_closed) notifyListeners();
  }

  Future<void> _dispatch(String id, Object? value) async {
    if (id == secondaryId && secondary != null) {
      if (id == 'signOut') {
        await account.signOut();
        if (!account.signedIn && account.error == null) {
          notice = tr('已退出登录，本机书库和阅读记录已保留。');
        }
      } else {
        _dismissedError = account.error;
        _show(switch (step) {
          _Step.login =>
            account.inviteRequired ? _Step.register : _Step.registerEmail,
          _Step.delete ||
          _Step.security ||
          _Step.library ||
          _Step.publishSettings => _Step.sync,
          _Step.bind || _Step.revoke => _Step.security,
          _ => _Step.login,
        });
      }
      return;
    }
    for (final (page, _) in links) {
      if (id != 'go-${page.name}') continue;
      _dismissedError = account.error;
      _show(page);
      if (page == _Step.security) await account.loadSecurity();
      return;
    }
    switch (step) {
      case _Step.restore:
        if (id == 'restore') await account.restore();
      case _Step.library || _Step.publishSettings:
        if (id == 'autoLibrary' && value is bool) {
          await account.setAutoLibrary(
            value,
            useLocalSettings: step == _Step.publishSettings,
          );
          return;
        }
        if (id != step.name) return;
        await account.syncLibrary(
          useLocalSettings: step == _Step.publishSettings,
        );
        if (account.signedIn && account.error == null) {
          _show(_Step.sync);
          notice = tr('书库与个人资料已同步。');
        }
      case _Step.sync:
        switch (id) {
          case 'auto':
            if (value is bool) await account.setAutoSync(value);
          case 'sync':
            await account.syncNow();
          case 'remove':
            _dismissedError = account.error;
            _show(_Step.delete);
        }
      case _Step.security:
        if (id == 'security') {
          await account.loadSecurity();
        } else {
          for (final device in devices) {
            if (!device.current && id == 'revoke-${device.id}') {
              _show(_Step.revoke, target: device);
              break;
            }
          }
        }
      case _Step.revoke:
        final target = _target!;
        if (id != 'revoke' ||
            target.current ||
            !account.devices.contains(target)) {
          return;
        }
        await account.revokeDevice(target.id);
        if (account.signedIn && account.error == null) {
          _show(_Step.security);
          notice = tr('已让该设备退出登录。');
        }
      default:
        final sending = id == requestId && canRequestCode;
        if (value is Map && (id == step.name || sending)) {
          await _submit(value, sending);
        }
    }
  }

  Future<void> _submit(Map values, bool sending) async {
    String read(_Input field) => switch (values[field.name]) {
      String text => text,
      _ => '',
    };
    final username = read(_Input.username).trim().toLowerCase();
    final email = read(_Input.email).trim().toLowerCase();
    final invite = read(_Input.invite).trim();
    final code = read(_Input.code).trim();
    final password = read(switch (step) {
      _Step.delete => _Input.deletePassword,
      _Step.bind => _Input.currentPassword,
      _ => _Input.password,
    });
    // Match the server's NFC length check without changing the submitted password.
    final passwordLength = unicode.nfc(password).runes.length;
    final fields = inputs;
    if (!sending &&
        fields.contains(_Input.username) &&
        !_username.hasMatch(username) &&
        !(step == _Step.login && validCloudEmail(username))) {
      _validation = step == _Step.login
          ? tr('请输入有效的用户名或邮箱。')
          : tr('用户名须以字母或数字开头，仅可使用 3 至 32 位英文字母、数字、下划线或连字符。');
    } else if ((!sending || step == _Step.bind) &&
        step != _Step.loginCode &&
        (password.trim().isEmpty ||
            passwordLength < 12 ||
            passwordLength > 128)) {
      _validation = tr('密码长度应为 12 至 128 个字符。');
    } else if (!sending &&
        fields.contains(_Input.repeat) &&
        password != read(_Input.repeat)) {
      _validation = tr('两次输入的密码不一致。');
    } else if (fields.contains(_Input.invite) && !_invite.hasMatch(invite)) {
      _validation = tr('请输入完整的 32 位一次性邀请码。');
    } else if (fields.contains(_Input.email) && !validCloudEmail(email)) {
      _validation = tr('请输入有效的邮箱地址。');
    } else if (sending) {
      await _request(email, invite, password);
    } else if (fields.contains(_Input.code) && !_code.hasMatch(code)) {
      _validation = tr('请输入 6 位数字验证码。');
    } else {
      switch (step) {
        case _Step.login:
          await account.signIn(username, password);
        case _Step.register:
          await account.register(username, password, invite);
        case _Step.registerEmail:
          await account.registerEmail(username, password, invite, email, code);
        case _Step.loginCode:
          await account.signInWithCode(email, code);
        case _Step.reset:
          await account.resetPassword(email, code, password);
          if (account.error == null && step == _Step.reset) {
            _show(_Step.login);
            notice = tr('密码已重设，请使用新密码登录。');
          }
        case _Step.bind:
          await account.bindEmail(email, code, password);
          if (account.error == null && account.signedIn) {
            _show(_Step.security);
            notice = tr('邮箱已绑定，其他设备已退出登录。');
          }
        case _Step.delete:
          await account.deleteAccount(password);
          if (!account.signedIn && account.error == null) {
            notice = tr('账号与云端阅读进度、书库及个人资料已删除，本机数据已保留。');
          }
        default:
          return;
      }
    }
  }

  Future<void> _request(String email, String invite, String password) async {
    if (_cooldowns[email] case final timer?) {
      _waiting = timer;
      _validation = _waitMessage;
      return;
    }
    final page = step;
    await account.requestCode(
      page.purpose!,
      email,
      invite: inputs.contains(_Input.invite) ? invite : null,
      password: page == _Step.bind ? password : null,
    );
    if (_closed || step != page || account.error != null) return;
    notice = tr('请检查收件箱。验证码 10 分钟内有效，60 秒后可重新发送。');
    _waiting = _cooldowns[email] = Timer(const Duration(seconds: 60), () {
      if (_cooldowns.remove(email) != _waiting) return;
      _waiting = null;
      if (_validation == _waitMessage) _validation = null;
      notifyListeners();
    });
  }

  String get _waitMessage => tr('同一邮箱每 60 秒只能发送一次验证码，请稍后再试。');
}

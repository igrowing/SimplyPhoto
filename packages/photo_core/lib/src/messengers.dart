/// Messengers whose photos form one album (`COL-7`), in the order shown.
enum Messenger {
  /// WhatsApp.
  whatsApp('WhatsApp'),

  /// WhatsApp Business.
  whatsAppBusiness('WhatsApp Business'),

  /// Viber.
  viber('Viber'),

  /// Telegram.
  telegram('Telegram'),

  /// Signal.
  signal('Signal'),

  /// Messenger of Facebook.
  messenger('Messenger'),

  /// WeChat.
  weChat('WeChat'),

  /// LINE.
  line('LINE'),

  /// KakaoTalk.
  kakaoTalk('KakaoTalk');

  const Messenger(this.title);

  /// Name of the app. It is the same in every language.
  final String title;
}

RegExp _folders(String pattern) => RegExp('^(?:$pattern)(?:/|\$)', caseSensitive: false);

/// Where the messengers save images and videos. Stickers and profile pictures are not among them.
final _known = {
  Messenger.whatsApp: _folders(
    r'(?:android/media/com\.whatsapp/)?whatsapp/media/whatsapp (?:images|video|video notes|animated gifs)',
  ),
  Messenger.whatsAppBusiness: _folders(
    r'(?:android/media/com\.whatsapp\.w4b/)?whatsapp business/media/'
    r'whatsapp business (?:images|video|video notes|animated gifs)',
  ),
  Messenger.viber: _folders(
    r'(?:android/media/com\.viber\.voip/)?viber/media/viber (?:images|videos)|(?:pictures|movies)/viber',
  ),
  Messenger.telegram: _folders(
    r'(?:android/media/org\.telegram\.messenger/)?telegram/telegram (?:images|video)|(?:pictures|movies)/telegram',
  ),
  Messenger.signal: _folders('(?:pictures|movies)/signal'),
  Messenger.messenger: _folders('(?:dcim|pictures|movies)/messenger'),
  Messenger.weChat: _folders('(?:pictures|movies)/(?:weixin|wechat)|tencent/micromsg/weixin'),
  Messenger.line: _folders('(?:pictures|movies)/line'),
  Messenger.kakaoTalk: _folders('(?:pictures|movies)/kakaotalk'),
};

/// The messenger that saves photos in the folder [relativePath], or `null`.
Messenger? messengerOf(String relativePath) {
  for (final MapEntry(:key, :value) in _known.entries) {
    if (value.hasMatch(relativePath)) return key;
  }
  return null;
}

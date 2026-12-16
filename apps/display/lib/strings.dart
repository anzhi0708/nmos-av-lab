/// Minimal localization table (English default, Chinese and Korean reserved).
///
/// Non-ASCII strings are written with \u escapes so source encoding is never an
/// issue across Windows tools.
class DisplayStrings {
  DisplayStrings(this.locale);

  final String locale; // en | zh | ko

  static const Map<String, Map<String, String>> _table = {
    'en': {
      'title': 'NMOS Display',
      'online': 'ONLINE',
      'offline': 'OFFLINE',
      'video_wall': 'VIDEO WALL',
      'video_wall_help': 'Tap a display to focus; use layout buttons for 1/2/4 views',
      'tab_displays': 'Displays',
      'tab_receivers': 'Receivers',
      'tab_network': 'Network',
      'tab_diagnostics': 'Diagnostics',
      'tab_logs': 'Logs',
      'tab_settings': 'Settings',
      'no_signal': 'NO SIGNAL',
      'idle': 'IDLE',
      'connecting': 'CONNECTING',
      'playing': 'PLAYING',
      'error': 'ERROR',
      'add_receiver': 'Add Receiver',
      'rename': 'Rename',
      'remove': 'Remove',
      'disconnect': 'Disconnect',
      'fullscreen': 'Fullscreen',
      'exit_fullscreen': 'Exit Fullscreen',
    },
    'zh': {
      'title': 'NMOS Display',
      'online': '\u5728\u7ebf',
      'offline': '\u79bb\u7ebf',
      'video_wall': '\u89c6\u9891\u5899',
      'video_wall_help': '\u70b9\u51fb\u753b\u9762\u805a\u7126\uff0c\u4f7f\u7528\u5e03\u5c40\u6309\u94ae\u5207\u6362 1/2/4 \u8def',
      'tab_displays': '\u663e\u793a',
      'tab_receivers': '\u63a5\u6536\u5668',
      'tab_network': '\u7f51\u7edc',
      'tab_diagnostics': '\u8bca\u65ad',
      'tab_logs': '\u65e5\u5fd7',
      'tab_settings': '\u8bbe\u7f6e',
      'no_signal': '\u65e0\u4fe1\u53f7',
      'idle': '\u7a7a\u95f2',
      'connecting': '\u8fde\u63a5\u4e2d',
      'playing': '\u64ad\u653e\u4e2d',
      'error': '\u9519\u8bef',
      'add_receiver': '\u6dfb\u52a0\u63a5\u6536\u5668',
      'rename': '\u91cd\u547d\u540d',
      'remove': '\u5220\u9664',
      'disconnect': '\u65ad\u5f00',
      'fullscreen': '\u5168\u5c4f',
      'exit_fullscreen': '\u9000\u51fa\u5168\u5c4f',
    },
    'ko': {
      'title': 'NMOS Display',
      'online': '\uc628\ub77c\uc778',
      'offline': '\uc624\ud504\ub77c\uc778',
      'video_wall': '\ube44\ub514\uc624 \uc6d4',
      'video_wall_help': '\ud654\uba74\uc744 \ud574\uc9c0\ud558\uace0 1/2/4 \ub808\uc774\uc544\uc6c3\uc744 \uc804\ud658\ud558\uc138\uc694',
      'tab_displays': '\ub514\uc2a4\ud50c\ub808\uc774',
      'tab_receivers': '\ub9ac\uc2dc\ubc84',
      'tab_network': '\ub124\ud2b8\uc6cc\ud06c',
      'tab_diagnostics': '\uc9c4\ub2e8',
      'tab_logs': '\ub85c\uadf8',
      'tab_settings': '\uc124\uc815',
      'no_signal': '\uc2e0\ud638 \uc5c6\uc74c',
      'idle': '\ub300\uae30',
      'connecting': '\uc5f0\uacb0 \uc911',
      'playing': '\uc7ac\uc0dd \uc911',
      'error': '\uc624\ub958',
      'add_receiver': '\ub9ac\uc2dc\ubc84 \ucd94\uac00',
      'rename': '\uc774\ub984 \ubcc0\uacbd',
      'remove': '\uc0ad\uc81c',
      'disconnect': '\uc5f0\uacb0 \ud574\uc81c',
      'fullscreen': '\uc804\uccb4 \ud654\uba74',
      'exit_fullscreen': '\uc804\uccb4 \ud654\uba74 \uc885\ub8cc',
    },
  };

  String t(String key) {
    final lang = _table[locale] ?? _table['en']!;
    return lang[key] ?? _table['en']![key] ?? key;
  }
}

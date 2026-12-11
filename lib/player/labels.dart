import '../api/jellyfin_api.dart';

const Map<String, String> _langs = {
  'eng': 'English', 'jpn': 'Japanese', 'ben': 'Bengali', 'hin': 'Hindi', 'kor': 'Korean',
  'spa': 'Spanish', 'fre': 'French', 'fra': 'French', 'ger': 'German', 'deu': 'German',
  'ita': 'Italian', 'por': 'Portuguese', 'rus': 'Russian', 'chi': 'Chinese', 'zho': 'Chinese',
  'ara': 'Arabic', 'tha': 'Thai', 'tur': 'Turkish', 'dut': 'Dutch', 'nld': 'Dutch',
  'swe': 'Swedish', 'pol': 'Polish', 'vie': 'Vietnamese', 'ind': 'Indonesian', 'may': 'Malay',
  'msa': 'Malay', 'urd': 'Urdu', 'tam': 'Tamil', 'tel': 'Telugu', 'heb': 'Hebrew',
  'gre': 'Greek', 'ell': 'Greek', 'dan': 'Danish', 'nor': 'Norwegian', 'fin': 'Finnish',
  'cze': 'Czech', 'ces': 'Czech', 'hun': 'Hungarian', 'rum': 'Romanian', 'ron': 'Romanian',
  'ukr': 'Ukrainian', 'per': 'Persian', 'fas': 'Persian',
};

String langName(String? code) {
  if (code == null || code.isEmpty || code == 'und' || code == 'auto') return 'Unknown';
  return _langs[code.toLowerCase()] ?? code.toUpperCase();
}

String codecName(String? c) {
  switch ((c ?? '').toLowerCase()) {
    case 'aac':
      return 'AAC';
    case 'ac3':
      return 'AC3';
    case 'eac3':
      return 'E-AC3';
    case 'dts':
      return 'DTS';
    case 'truehd':
      return 'TrueHD';
    case 'flac':
      return 'FLAC';
    case 'opus':
      return 'Opus';
    case 'mp3':
      return 'MP3';
    case 'hevc':
      return 'HEVC';
    case 'h264':
      return 'H.264';
    case 'av1':
      return 'AV1';
    case 'vp9':
      return 'VP9';
    case 'subrip':
    case 'srt':
      return 'SRT';
    case 'ass':
      return 'ASS';
    case 'ssa':
      return 'SSA';
    case 'webvtt':
      return 'WebVTT';
    case 'mov_text':
      return 'Text';
    case 'hdmv_pgs_subtitle':
    case 'pgssub':
      return 'PGS';
    case 'dvd_subtitle':
    case 'dvdsub':
      return 'VobSub';
    default:
      return (c ?? '').toUpperCase();
  }
}

String channelLayout(int? n) {
  switch (n) {
    case 1:
      return '1.0';
    case 2:
      return '2.0';
    case 6:
      return '5.1';
    case 8:
      return '7.1';
    case null:
      return '';
    default:
      return '${n}ch';
  }
}

String resolutionLabel(int? w, int? h) {
  final width = w ?? 0;
  if (width >= 3600) return '4K';
  if (width >= 2500) return '1440p';
  if (width >= 1800) return '1080p';
  if (width >= 1200) return '720p';
  if (width > 0) return '${h ?? width}p';
  return '';
}

String audioStreamLabel(StreamInfo s) {
  final parts = <String>[
    langName(s.language),
    if ((s.codec ?? '').isNotEmpty) codecName(s.codec),
    if (channelLayout(s.channels).isNotEmpty) channelLayout(s.channels),
  ];
  final t = (s.title ?? '').trim();
  if (t.isNotEmpty && t.toLowerCase() != langName(s.language).toLowerCase() &&
      !parts.any((p) => t.toLowerCase().contains(p.toLowerCase()))) {
    parts.add(t);
  }
  return parts.join(' · ');
}

String subtitleStreamLabel(StreamInfo s) {
  final title = (s.title ?? '').toLowerCase();
  return [
    langName(s.language),
    if (s.isForced || title.contains('forced')) 'Forced',
    if (title.contains('sdh') || title.contains('hearing')) 'SDH',
    if ((s.codec ?? '').isNotEmpty) codecName(s.codec),
  ].join(' · ');
}

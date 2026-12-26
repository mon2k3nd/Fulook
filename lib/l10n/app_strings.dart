import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';

/// Supported language modes for Fulook.
enum AppLanguage {
  system,
  vi,
  en,
  zh,
  ja,
  ko,
  fr,
  es,
}

/// Centralized multi-language (`vi`, `en`, `zh`, `ja`, `ko`, `fr`, `es`) UI copy for Fulook.
class AppStrings {
  const AppStrings._(this.langCode);

  final String langCode;
  bool get isVi => langCode == 'vi';

  static const Set<String> supportedCodes = {
    'vi',
    'en',
    'zh',
    'ja',
    'ko',
    'fr',
    'es',
  };

  static const String keyResolvedLang = 'fulook_resolved_lang_v1';

  static AppLanguage _currentLanguage = AppLanguage.system;
  static String _resolvedLangCode = 'vi';
  static AppStrings _current = const AppStrings._('vi');

  static AppStrings get current => _current;
  static String get resolvedLangCode => _resolvedLangCode;
  static AppLanguage get currentLanguage => _currentLanguage;
  static bool get isVietnamese => _resolvedLangCode == 'vi';

  String tr(String vi, String en) {
    if (langCode == 'vi') return vi;
    if (langCode == 'en') return en;
    return _extraTranslations[langCode]?[en] ?? en;
  }

  static String t(String vi, String en) => current.tr(vi, en);

  static String nativeNameFor(AppLanguage lang) => switch (lang) {
        AppLanguage.system => current.languageSystem,
        AppLanguage.vi => 'Tiếng Việt',
        AppLanguage.en => 'English',
        AppLanguage.zh => '中文 (简体)',
        AppLanguage.ja => '日本語',
        AppLanguage.ko => '한국어',
        AppLanguage.fr => 'Français',
        AppLanguage.es => 'Español',
      };

  static String shortCodeLabel(AppLanguage lang) => switch (lang) {
        AppLanguage.system => 'AUTO',
        AppLanguage.vi => 'VI',
        AppLanguage.en => 'EN',
        AppLanguage.zh => 'ZH',
        AppLanguage.ja => 'JA',
        AppLanguage.ko => 'KO',
        AppLanguage.fr => 'FR',
        AppLanguage.es => 'ES',
      };

  /// Updates the active [AppStrings] instance from [lang] and optional [systemLocale].
  static void updateFromLanguage(AppLanguage lang, [Locale? systemLocale]) {
    _currentLanguage = lang;
    switch (lang) {
      case AppLanguage.vi:
        _resolvedLangCode = 'vi';
      case AppLanguage.en:
        _resolvedLangCode = 'en';
      case AppLanguage.zh:
        _resolvedLangCode = 'zh';
      case AppLanguage.ja:
        _resolvedLangCode = 'ja';
      case AppLanguage.ko:
        _resolvedLangCode = 'ko';
      case AppLanguage.fr:
        _resolvedLangCode = 'fr';
      case AppLanguage.es:
        _resolvedLangCode = 'es';
      case AppLanguage.system:
        final locale = systemLocale ?? PlatformDispatcher.instance.locale;
        final code = locale.languageCode.toLowerCase();
        _resolvedLangCode = supportedCodes.contains(code) ? code : 'en';
    }
    _current = AppStrings._(_resolvedLangCode);
  }

  /// Persists the resolved language code (`'vi'` or `'en'`) so native Android
  /// and iOS background receivers use the same language.
  static Future<void> syncResolvedLanguageToPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyResolvedLang, _resolvedLangCode);
  }

  // ---------------------------------------------------------------------------
  // App-wide actions
  // ---------------------------------------------------------------------------
  String get cancel => tr('Hủy', 'Cancel');
  String get save => tr('Lưu', 'Save');
  String get delete => tr('Xóa', 'Delete');
  String get confirm => tr('Xác nhận', 'Confirm');
  String get openSettings => tr('Mở cài đặt', 'Open Settings');
  String get later => tr('Để sau', 'Later');
  String get retry => tr('Thử lại', 'Retry');
  String get loading => tr('Đang tải...', 'Loading...');
  String get errorTitle => tr('Đã xảy ra lỗi', 'Something went wrong');
  String get done => tr('Xong', 'Done');
  String get close => tr('Đóng', 'Close');
  String get share => tr('Chia sẻ', 'Share');
  String get copy => tr('Sao chép', 'Copy');
  String get reset => tr('Đặt lại', 'Reset');
  String get allow => tr('Cho phép', 'Allow');

  // ---------------------------------------------------------------------------
  // Language settings
  // ---------------------------------------------------------------------------
  String get languageSectionTitle => tr('Ngôn ngữ', 'Language');
  String get languageSystem => tr('Theo hệ thống', 'System default');
  String get languageVietnamese => 'Tiếng Việt';
  String get languageEnglish => 'English';
  String get languageSubtitle => tr(
      'Áp dụng cho toàn bộ giao diện và thông báo',
      'Applies across the entire app and notifications',
    );

  static const Map<String, Map<String, String>> _extraTranslations = {
    'zh': {
      'Settings': '设置',
      'SETTINGS': '设置',
      'Back': '返回',
      'Cancel': '取消',
      'Confirm': '确认',
      'Close': '关闭',
      'Done': '完成',
      'Reset': '重置',
      'Save': '保存',
      'Delete': '删除',
      'On': '开启',
      'Off': '关闭',
      'Appearance & Language': '外观与语言',
      'APPEARANCE': '外观',
      'Language': '语言',
      'System default': '跟随系统',
      'System': '跟随系统',
      'Camera': '相机',
      'GPS Stamp': 'GPS 水印',
      'Storage & Data': '存储与数据',
      'Notifications & Sound': '通知与声音',
      'Notifications': '通知',
      'Enable notifications': '启用通知',
      'Shutter sound': '快门声',
      'LOCATION & SECURITY': '定位与安全',
      'GPS & Satellites': 'GPS 与卫星',
      '0m Anchor & Places': '0m 锚点与地点',
      'Security & SHA-256 Integrity': '安全与 SHA-256 校验',
      'SUPPORT & INFO': '支持与信息',
      'Rate': '评分',
      'User Guide': '使用指南',
      'Privacy Policy': '隐私政策',
      'Version & Updates': '版本与更新',
      'Reset all settings to defaults': '恢复默认设置',
      'Upgrade': '升级',
      'Soft': '柔和浅色',
      'Light': '纯净浅色',
      'Dark': '柔和深色',
      'Original': '原图',
      'Clear': '清晰',
      'B&W': '黑白',
      'PHOTO': '照片',
      'VIDEO': '视频',
      'SCAN': '扫描',
      'Misty corner': '角部渐变',
      'Circle': '圆形',
      'Rounded': '圆角',
      'Square': '方形',
      'Map shape': '地图形状',
      'Map position': '地图位置',
      '3 other corners': '其余 3 个角落',
      'Use Before photo stamp & map?': '套用前一张照片的水印与地图设置？',
      'Apply': '应用',
      'Applied Before photo stamp & map settings': '已套用前一张照片的水印与地图设置',
      'AUTOMATIC UPDATES': '自动更新',
      'WHAT’S NEW': '本次更新内容',
      'Auto-download updates in background': '有新版本时自动后台下载',
      'Restart & install': '重启并安装',
      'Download update': '后台下载更新',
      'Update ready to install': '新版本已准备好安装',
      'Up to date': '已是最新版本',
      'Open Fulook on Google Play': '在 Google Play 打开 Fulook',
      'Ready': '可安装',
      'Built-in corner map stays opposite the stamp': '默认角部地图自动固定在水印对角',
      'Bottom left': '左下角',
      'Bottom right': '右下角',
      'Top left': '左上角',
      'Top right': '右上角',
      'Custom map pin': '自定义地图图钉',
      'Drag map to position pin': '拖动地图调整图钉位置',
      'Apply pin': '应用图钉',
      'GPS Default': '默认 GPS',
      'Search place...': '搜索地点...',
      'Enter coordinates (lat, lng)': '输入坐标 (纬度, 经度)',
      'My location': '我的位置',
      'Saved places': '已保存地点',
      'Automatic from live GPS': '自动跟随实时 GPS',
      'Details': '详情',
      'Photo': '照片',
      'Video': '视频',
      'File & Capture': '文件与拍摄',
      'Location': '位置',
      'Project & Note': '项目与备注',
      'Edit note': '编辑备注',
      'Open Maps': '打开地图',
      'Copy': '复制',
      'Share': '分享',
      'Integrity Verification': '完整性校验',
      'Verify Single File': '校验单个文件',
      'Full Library': '全部图库',
      'GPS & CoreLocation Status': 'GPS 与 CoreLocation 状态',
      'Refresh location': '刷新定位',
      'Accuracy': '精度',
      'Altitude': '海拔',
      'Fix Quality': '信号质量',
      'Recent': '刚拍摄',
      'Quick': '快捷设置',
      'Pin': '固定',
      'Unpin': '取消固定',
      'Align': '对齐',
      'Saved': '已保存',
      'Pinned': '已固定',
      'Saving...': '正在保存...',
      'Outer screen': '外屏',
      'Rear selfie': '后置自拍',
      'Rear camera': '后置相机',
      'Swap side': '切换侧边',
      'Collapse': '收起',
      'Look at the lens': '请看镜头',
      'Outer preview active': '外屏预览已开启',
      'New photos appear here': '新拍摄的照片将显示在此处',
      'Open Quick Settings': '打开快捷设置',
      'Pick reference photo': '选择参考照片',
    },
    'ja': {
      'Settings': '設定',
      'SETTINGS': '設定',
      'Back': '戻る',
      'Cancel': 'キャンセル',
      'Confirm': '確認',
      'Close': '閉じる',
      'Done': '完了',
      'Reset': 'リセット',
      'Save': '保存',
      'Delete': '削除',
      'On': 'オン',
      'Off': 'オフ',
      'Appearance & Language': '外観と言語',
      'APPEARANCE': '外観',
      'Language': '言語',
      'System default': 'システム設定',
      'System': 'システム',
      'Camera': 'カメラ',
      'GPS Stamp': 'GPS スタンプ',
      'Storage & Data': 'ストレージとデータ',
      'Notifications & Sound': '通知とサウンド',
      'Notifications': '通知',
      'Enable notifications': '通知を有効にする',
      'Shutter sound': 'シャッター音',
      'LOCATION & SECURITY': '位置情報とセキュリティ',
      'GPS & Satellites': 'GPS と衛星',
      '0m Anchor & Places': '0m 基準点と場所',
      'Security & SHA-256 Integrity': 'セキュリティと SHA-256',
      'SUPPORT & INFO': 'サポートと情報',
      'Rate': '評価',
      'User Guide': '使い方ガイド',
      'Privacy Policy': 'プライバシーポリシー',
      'Version & Updates': 'バージョンと更新',
      'Reset all settings to defaults': 'すべての設定をリセット',
      'Upgrade': 'アップグレード',
      'Soft': 'ソフト',
      'Light': 'ライト',
      'Dark': 'ダーク',
      'Original': 'オリジナル',
      'Clear': 'クリア',
      'B&W': '白黒',
      'PHOTO': '写真',
      'VIDEO': '動画',
      'SCAN': 'スキャン',
      'Misty corner': 'コーナー透過',
      'Circle': '円形',
      'Rounded': '角丸',
      'Square': '正方形',
      'Map shape': '地図の形',
      'Map position': '地図の位置',
      '3 other corners': '他の3つの角',
      'Use Before photo stamp & map?': '前の写真のスタンプ・地図設定を適用しますか？',
      'Apply': '適用',
      'Applied Before photo stamp & map settings': '前の写真のスタンプ・地図設定を適用しました',
      'AUTOMATIC UPDATES': '自動アップデート',
      'WHAT’S NEW': '最新バージョンの新機能',
      'Auto-download updates in background': 'バックグラウンドで自動ダウンロード',
      'Restart & install': '再起動してインストール',
      'Download update': 'アップデートをダウンロード',
      'Update ready to install': 'インストールの準備完了',
      'Up to date': '最新バージョンです',
      'Open Fulook on Google Play': 'Google PlayでFulookを開く',
      'Ready': '準備完了',
      'Built-in corner map stays opposite the stamp': '標準コーナー地図はスタンプの反対側に固定されます',
      'Bottom left': '左下',
      'Bottom right': '右下',
      'Top left': '左上',
      'Top right': '右上',
      'Custom map pin': '地図ピンを自由設定',
      'Drag map to position pin': '地図を動かしてピン位置を調整',
      'Apply pin': 'ピンを適用',
      'GPS Default': 'GPS 自動',
      'Search place...': '場所を検索...',
      'Enter coordinates (lat, lng)': '座標を入力 (緯度, 経度)',
      'My location': '現在地',
      'Saved places': '保存した場所',
      'Automatic from live GPS': 'リアルタイム GPS 自動取得',
      'Details': '詳細',
      'Photo': '写真',
      'Video': '動画',
      'File & Capture': 'ファイルと撮影情報',
      'Location': '位置情報',
      'Project & Note': 'プロジェクトとメモ',
      'Edit note': 'メモを編集',
      'Open Maps': 'マップで開く',
      'Copy': 'コピー',
      'Share': '共有',
      'Integrity Verification': '整合性チェック',
      'Verify Single File': '単一ファイルを検証',
      'Full Library': 'ライブラリ全体',
      'GPS & CoreLocation Status': 'GPS と CoreLocation 状態',
      'Refresh location': '位置情報を更新',
      'Accuracy': '精度',
      'Altitude': '標高',
      'Fix Quality': '測位品質',
      'Recent': '撮影済み',
      'Quick': 'クイック',
      'Pin': '固定',
      'Unpin': '固定解除',
      'Align': '重ね合わせ',
      'Saved': '保存済み',
      'Pinned': '固定中',
      'Saving...': '保存中...',
      'Outer screen': 'カバー画面',
      'Rear selfie': '背面セルフィー',
      'Rear camera': '背面カメラ',
      'Swap side': '左右切替',
      'Collapse': '折りたたむ',
      'Look at the lens': 'レンズを見てください',
      'Outer preview active': 'カバー画面プレビュー中',
      'New photos appear here': '撮影した写真がここに表示されます',
      'Open Quick Settings': 'クイック設定を開く',
      'Pick reference photo': '参考写真を選択',
    },
    'ko': {
      'Settings': '설정',
      'SETTINGS': '설정',
      'Back': '뒤로',
      'Cancel': '취소',
      'Confirm': '확인',
      'Close': '닫기',
      'Done': '완료',
      'Reset': '초기화',
      'Save': '저장',
      'Delete': '삭제',
      'On': '켜짐',
      'Off': '꺼짐',
      'Appearance & Language': '화면 및 언어',
      'APPEARANCE': '화면 테마',
      'Language': '언어',
      'System default': '시스템 기본값',
      'System': '시스템',
      'Camera': '카메라',
      'GPS Stamp': 'GPS 스탬프',
      'Storage & Data': '저장 공간 및 데이터',
      'Notifications & Sound': '알림 및 소리',
      'Notifications': '알림',
      'Enable notifications': '알림 사용',
      'Shutter sound': '셔터음',
      'LOCATION & SECURITY': '위치 및 보안',
      'GPS & Satellites': 'GPS 및 위성',
      '0m Anchor & Places': '0m 기준점 및 장소',
      'Security & SHA-256 Integrity': '보안 및 SHA-256 무결성',
      'SUPPORT & INFO': '지원 및 정보',
      'Rate': '평가하기',
      'User Guide': '사용 가이드',
      'Privacy Policy': '개인정보 처리방침',
      'Version & Updates': '버전 및 업데이트',
      'Reset all settings to defaults': '모든 설정 초기화',
      'Upgrade': '업그레이드',
      'Soft': '소프트',
      'Light': '라이트',
      'Dark': '다크',
      'Original': '원본',
      'Clear': '선명하게',
      'B&W': '흑백',
      'PHOTO': '사진',
      'VIDEO': '동영상',
      'SCAN': '스캔',
      'Misty corner': '모서리 흐림',
      'Circle': '원형',
      'Rounded': '둥근 사각',
      'Square': '정사각',
      'Map shape': '지도 모양',
      'Map position': '지도 위치',
      '3 other corners': '나머지 3개 모서리',
      'Use Before photo stamp & map?': '이전 사진의 스탬프·지도 설정을 적용할까요?',
      'Apply': '적용',
      'Applied Before photo stamp & map settings': '이전 사진의 스탬프·지도 설정을 적용했습니다',
      'AUTOMATIC UPDATES': '자동 업데이트',
      'WHAT’S NEW': '이번 버전의 새로운 기능',
      'Auto-download updates in background': '백그라운드에서 자동 다운로드',
      'Restart & install': '재시작 후 설치',
      'Download update': '업데이트 다운로드',
      'Update ready to install': '설치 준비 완료',
      'Up to date': '최신 버전입니다',
      'Open Fulook on Google Play': 'Google Play에서 Fulook 열기',
      'Ready': '설치 준비',
      'Built-in corner map stays opposite the stamp': '기본 모서리 지도는 스탬프 반대쪽에 고정됩니다',
      'Bottom left': '왼쪽 하단',
      'Bottom right': '오른쪽 하단',
      'Top left': '왼쪽 상단',
      'Top right': '오른쪽 상단',
      'Custom map pin': '지도 핀 위치 지정',
      'Drag map to position pin': '지도를 움직여 핀 위치를 맞추세요',
      'Apply pin': '핀 적용',
      'GPS Default': '기본 GPS',
      'Search place...': '장소 검색...',
      'Enter coordinates (lat, lng)': '좌표 입력 (위도, 경도)',
      'My location': '내 위치',
      'Saved places': '저장된 장소',
      'Automatic from live GPS': '실시간 GPS 자동 연동',
      'Details': '상세 정보',
      'Photo': '사진',
      'Video': '동영상',
      'File & Capture': '파일 및 촬영 정보',
      'Location': '위치',
      'Project & Note': '프로젝트 및 메모',
      'Edit note': '메모 편집',
      'Open Maps': '지도에서 열기',
      'Copy': '복사',
      'Share': '공유',
      'Integrity Verification': '무결성 검사',
      'Verify Single File': '단일 파일 검사',
      'Full Library': '전체 라이브러리',
      'GPS & CoreLocation Status': 'GPS 및 CoreLocation 상태',
      'Refresh location': '위치 새로고침',
      'Accuracy': '정확도',
      'Altitude': '고도',
      'Fix Quality': '측위 품질',
      'Recent': '방금 찍은 사진',
      'Quick': '빠른 설정',
      'Pin': '고정',
      'Unpin': '고정 해제',
      'Align': '겹쳐 맞추기',
      'Saved': '저장됨',
      'Pinned': '고정됨',
      'Saving...': '저장 중...',
      'Outer screen': '커버 화면',
      'Rear selfie': '후면 셀피',
      'Rear camera': '후면 카메라',
      'Swap side': '위치 전환',
      'Collapse': '접기',
      'Look at the lens': '렌즈를 바라봐 주세요',
      'Outer preview active': '커버 화면 미리보기 켜짐',
      'New photos appear here': '새 사진이 여기에 표시됩니다',
      'Open Quick Settings': '빠른 설정 열기',
      'Pick reference photo': '참고 사진 선택',
    },
    'fr': {
      'Settings': 'Paramètres',
      'SETTINGS': 'PARAMÈTRES',
      'Back': 'Retour',
      'Cancel': 'Annuler',
      'Confirm': 'Confirmer',
      'Close': 'Fermer',
      'Done': 'Terminé',
      'Reset': 'Réinitialiser',
      'Save': 'Enregistrer',
      'Delete': 'Supprimer',
      'On': 'Activé',
      'Off': 'Désactivé',
      'Appearance & Language': 'Apparence et langue',
      'APPEARANCE': 'APPARENCE',
      'Language': 'Langue',
      'System default': 'Par défaut du système',
      'System': 'Système',
      'Camera': 'Appareil photo',
      'GPS Stamp': 'Horodatage GPS',
      'Storage & Data': 'Stockage et données',
      'Notifications & Sound': 'Notifications et son',
      'Notifications': 'Notifications',
      'Enable notifications': 'Activer les notifications',
      'Shutter sound': 'Son de l’obturateur',
      'LOCATION & SECURITY': 'LOCALISATION ET SÉCURITÉ',
      'GPS & Satellites': 'GPS et satellites',
      '0m Anchor & Places': 'Repère 0m et lieux',
      'Security & SHA-256 Integrity': 'Sécurité et intégrité SHA-256',
      'SUPPORT & INFO': 'AIDE ET INFOS',
      'Rate': 'Évaluer',
      'User Guide': 'Guide d’utilisation',
      'Privacy Policy': 'Politique de confidentialité',
      'Version & Updates': 'Version et mises à jour',
      'Reset all settings to defaults': 'Réinitialiser tous les paramètres',
      'Upgrade': 'Mettre à niveau',
      'Soft': 'Doux',
      'Light': 'Clair',
      'Dark': 'Sombre',
      'Original': 'Original',
      'Clear': 'Net',
      'B&W': 'N&B',
      'PHOTO': 'PHOTO',
      'VIDEO': 'VIDÉO',
      'SCAN': 'SCAN',
      'Misty corner': 'Fondu d’angle',
      'Circle': 'Cercle',
      'Rounded': 'Arrondi',
      'Square': 'Carré',
      'Map shape': 'Forme de la carte',
      'Map position': 'Position de la carte',
      '3 other corners': '3 autres coins',
      'Use Before photo stamp & map?': 'Réutiliser le tampon et la carte précédents ?',
      'Apply': 'Appliquer',
      'Applied Before photo stamp & map settings': 'Paramètres tampon et carte de la photo précédente appliqués',
      'AUTOMATIC UPDATES': 'MISES À JOUR AUTOMATIQUES',
      'WHAT’S NEW': 'NOUVEAUTÉS',
      'Auto-download updates in background': 'Téléchargement auto en arrière-plan',
      'Restart & install': 'Redémarrer et installer',
      'Download update': 'Télécharger la mise à jour',
      'Update ready to install': 'Mise à jour prête à installer',
      'Up to date': 'À jour',
      'Open Fulook on Google Play': 'Ouvrir Fulook sur Google Play',
      'Ready': 'Prêt',
      'Built-in corner map stays opposite the stamp': 'La carte d’angle intégrée reste à l’opposé du tampon',
      'Bottom left': 'En bas à gauche',
      'Bottom right': 'En bas à droite',
      'Top left': 'En haut à gauche',
      'Top right': 'En haut à droite',
      'Custom map pin': 'Épingle de carte personnalisée',
      'Drag map to position pin': 'Déplacez la carte pour placer l’épingle',
      'Apply pin': 'Appliquer l’épingle',
      'GPS Default': 'GPS par défaut',
      'Search place...': 'Rechercher un lieu...',
      'Enter coordinates (lat, lng)': 'Saisir coordonnées (lat, lng)',
      'My location': 'Ma position',
      'Saved places': 'Lieux enregistrés',
      'Automatic from live GPS': 'Automatique depuis le GPS en direct',
      'Details': 'Détails',
      'Photo': 'Photo',
      'Video': 'Vidéo',
      'File & Capture': 'Fichier et capture',
      'Location': 'Localisation',
      'Project & Note': 'Projet et note',
      'Edit note': 'Modifier la note',
      'Open Maps': 'Ouvrir dans Plans',
      'Copy': 'Copier',
      'Share': 'Partager',
      'Integrity Verification': 'Vérification d’intégrité',
      'Verify Single File': 'Vérifier un fichier',
      'Full Library': 'Toute la bibliothèque',
      'GPS & CoreLocation Status': 'État GPS et CoreLocation',
      'Refresh location': 'Actualiser la position',
      'Accuracy': 'Précision',
      'Altitude': 'Altitude',
      'Fix Quality': 'Qualité du signal',
      'Recent': 'Récentes',
      'Quick': 'Rapide',
      'Pin': 'Épingler',
      'Unpin': 'Désépingler',
      'Align': 'Aligner',
      'Saved': 'Enregistrée',
      'Pinned': 'Épinglée',
      'Saving...': 'Enregistrement...',
      'Outer screen': 'Écran externe',
      'Rear selfie': 'Selfie arrière',
      'Rear camera': 'Caméra arrière',
      'Swap side': 'Inverser le côté',
      'Collapse': 'Réduire',
      'Look at the lens': 'Regardez l’objectif',
      'Outer preview active': 'Aperçu externe actif',
      'New photos appear here': 'Les nouvelles photos apparaîtront ici',
      'Open Quick Settings': 'Ouvrir les réglages rapides',
      'Pick reference photo': 'Choisir une photo de référence',
    },
    'es': {
      'Settings': 'Ajustes',
      'SETTINGS': 'AJUSTES',
      'Back': 'Atrás',
      'Cancel': 'Cancelar',
      'Confirm': 'Confirmar',
      'Close': 'Cerrar',
      'Done': 'Listo',
      'Reset': 'Restablecer',
      'Save': 'Guardar',
      'Delete': 'Eliminar',
      'On': 'Activado',
      'Off': 'Desactivado',
      'Appearance & Language': 'Apariencia e idioma',
      'APPEARANCE': 'APARIENCIA',
      'Language': 'Idioma',
      'System default': 'Predeterminado del sistema',
      'System': 'Sistema',
      'Camera': 'Cámara',
      'GPS Stamp': 'Sello GPS',
      'Storage & Data': 'Almacenamiento y datos',
      'Notifications & Sound': 'Notificaciones y sonido',
      'Notifications': 'Notificaciones',
      'Enable notifications': 'Activar notificaciones',
      'Shutter sound': 'Sonido del obturador',
      'LOCATION & SECURITY': 'UBICACIÓN Y SEGURIDAD',
      'GPS & Satellites': 'GPS y satélites',
      '0m Anchor & Places': 'Ancla 0m y lugares',
      'Security & SHA-256 Integrity': 'Seguridad e integridad SHA-256',
      'SUPPORT & INFO': 'SOPORTE E INFORMACIÓN',
      'Rate': 'Calificar',
      'User Guide': 'Guía de uso',
      'Privacy Policy': 'Política de privacidad',
      'Version & Updates': 'Versión y actualizaciones',
      'Reset all settings to defaults': 'Restablecer todos los ajustes',
      'Upgrade': 'Mejorar',
      'Soft': 'Suave',
      'Light': 'Claro',
      'Dark': 'Oscuro',
      'Original': 'Original',
      'Clear': 'Nítido',
      'B&W': 'B/N',
      'PHOTO': 'FOTO',
      'VIDEO': 'VÍDEO',
      'SCAN': 'ESCANEAR',
      'Misty corner': 'Esquina difusa',
      'Circle': 'Círculo',
      'Rounded': 'Redondeado',
      'Square': 'Cuadrado',
      'Map shape': 'Forma del mapa',
      'Map position': 'Posición del mapa',
      '3 other corners': 'Otras 3 esquinas',
      'Use Before photo stamp & map?': '¿Usar el sello y mapa de la foto anterior?',
      'Apply': 'Aplicar',
      'Applied Before photo stamp & map settings': 'Se aplicó el sello y mapa de la foto anterior',
      'AUTOMATIC UPDATES': 'ACTUALIZACIONES AUTOMÁTICAS',
      'WHAT’S NEW': 'NOVEDADES',
      'Auto-download updates in background': 'Descargar automáticamente en segundo plano',
      'Restart & install': 'Reiniciar e instalar',
      'Download update': 'Descargar actualización',
      'Update ready to install': 'Actualización lista para instalar',
      'Up to date': 'Actualizado',
      'Open Fulook on Google Play': 'Abrir Fulook en Google Play',
      'Ready': 'Listo',
      'Built-in corner map stays opposite the stamp': 'El mapa de esquina integrado se fija opuesto al sello',
      'Bottom left': 'Abajo izquierda',
      'Bottom right': 'Abajo derecha',
      'Top left': 'Arriba izquierda',
      'Top right': 'Arriba derecha',
      'Custom map pin': 'Pin de mapa personalizado',
      'Drag map to position pin': 'Arrastra el mapa para ubicar el pin',
      'Apply pin': 'Aplicar pin',
      'GPS Default': 'GPS predeterminado',
      'Search place...': 'Buscar lugar...',
      'Enter coordinates (lat, lng)': 'Ingresar coordenadas (lat, lng)',
      'My location': 'Mi ubicación',
      'Saved places': 'Lugares guardados',
      'Automatic from live GPS': 'Automático desde GPS en vivo',
      'Details': 'Detalles',
      'Photo': 'Foto',
      'Video': 'Vídeo',
      'File & Capture': 'Archivo y captura',
      'Location': 'Ubicación',
      'Project & Note': 'Proyecto y nota',
      'Edit note': 'Editar nota',
      'Open Maps': 'Abrir en Mapas',
      'Copy': 'Copiar',
      'Share': 'Compartir',
      'Integrity Verification': 'Verificación de integridad',
      'Verify Single File': 'Verificar un archivo',
      'Full Library': 'Biblioteca completa',
      'GPS & CoreLocation Status': 'Estado GPS y CoreLocation',
      'Refresh location': 'Actualizar ubicación',
      'Accuracy': 'Precisión',
      'Altitude': 'Altitud',
      'Fix Quality': 'Calidad de señal',
      'Recent': 'Recientes',
      'Quick': 'Rápido',
      'Pin': 'Fijar',
      'Unpin': 'Desfijar',
      'Align': 'Alinear',
      'Saved': 'Guardada',
      'Pinned': 'Fijada',
      'Saving...': 'Guardando...',
      'Outer screen': 'Pantalla ext.',
      'Rear selfie': 'Selfie trasera',
      'Rear camera': 'Cámara trasera',
      'Swap side': 'Cambiar lado',
      'Collapse': 'Ocultar',
      'Look at the lens': 'Mira a la lente',
      'Outer preview active': 'Vista previa externa activa',
      'New photos appear here': 'Las fotos nuevas aparecerán aquí',
      'Open Quick Settings': 'Abrir ajustes rápidos',
      'Pick reference photo': 'Elegir foto de referencia',
    },
  };

  // ---------------------------------------------------------------------------
  // Permission prompts & rationale dialogs
  // ---------------------------------------------------------------------------
  String get permNotificationTitle =>
      isVi ? 'Bật thông báo hằng ngày' : 'Enable daily notifications';
  String get permNotificationBody => isVi
      ? 'Fulook gửi tổng kết ảnh/video lúc 21:00 hoặc dự báo thời tiết ngày mai khi bạn chưa chụp ảnh.'
      : 'Fulook sends a 9:00 PM recap of your captures or tomorrow’s weather forecast if you haven’t taken any.';
  String get permNotificationSettingsBody => isVi
      ? 'Quyền thông báo đang bị tắt trong Cài đặt hệ thống. Hãy bật lại để nhận nhắc nhở lúc 21:00.'
      : 'Notifications are disabled in system settings. Enable them to receive the 9:00 PM daily reminder.';

  String get permExactAlarmTitle =>
      isVi ? 'Cho phép báo thức chính xác' : 'Allow exact alarms';
  String get permExactAlarmBody => isVi
      ? 'Android cần quyền "Báo thức & lời nhắc" để Fulook gửi thông báo đúng 21:00 ngay cả khi ứng dụng đã đóng.'
      : 'Android requires "Alarms & reminders" permission so Fulook can deliver your 9:00 PM reminder on time even when closed.';

  String get permCameraTitle => isVi ? 'Quyền truy cập Camera' : 'Camera access';
  String get permCameraBody => isVi
      ? 'Fulook cần quyền Camera để chụp ảnh và quay video thực địa.'
      : 'Fulook needs Camera access to capture field photos and record videos.';

  String get permLocationTitle =>
      isVi ? 'Quyền truy cập Vị trí' : 'Location access';
  String get permLocationBody => isVi
      ? 'Fulook dùng GPS để gắn tọa độ, địa chỉ thực địa vào ảnh và cập nhật dự báo thời tiết ngày mai.'
      : 'Fulook uses GPS to stamp coordinates and address onto photos and fetch tomorrow’s weather forecast.';

  String get permMicrophoneTitle =>
      isVi ? 'Quyền truy cập Micro' : 'Microphone access';
  String get permMicrophoneBody => isVi
      ? 'Fulook cần quyền Micro để thu âm khi bạn quay video.'
      : 'Fulook needs Microphone access to record audio in videos.';

  String get permGalleryTitle =>
      isVi ? 'Quyền Thư viện ảnh' : 'Photo library access';
  String get permGalleryBody => isVi
      ? 'Fulook cần quyền Thư viện để lưu và đồng bộ ảnh/video vào album thiết bị.'
      : 'Fulook needs Photo library access to save and sync captures to your device album.';

  String get permBatteryTitle =>
      isVi ? 'Tối ưu hóa pin' : 'Battery optimization';
  String get permBatteryBody => isVi
      ? 'Cho phép Fulook chạy không bị hạn chế pin để thông báo 21:00 không bị hệ thống trì hoãn.'
      : 'Allow unrestricted battery usage so the system does not delay your 9:00 PM reminder.';

  // ---------------------------------------------------------------------------
  // Daily 21:00 reminder & Weather forecast
  // ---------------------------------------------------------------------------
  String get dailyReminderChannelName =>
      isVi ? 'Nhắc nhở hằng ngày 21:00' : 'Daily 9:00 PM Reminder';
  String get dailyReminderChannelDesc => isVi
      ? 'Tổng kết ảnh/video trong ngày và dự báo thời tiết ngày mai lúc 21:00'
      : 'Daily capture summary and tomorrow’s weather forecast at 9:00 PM';

  String get dailyReminderTitleCount =>
      isVi ? '✨ Nhật ký Fulook hôm nay' : '✨ Today’s Fulook Recap';
  String get dailyReminderTitlePhotos =>
      isVi ? '📸 Tổng kết ngày cùng Fulook' : '📸 Daily Recap with Fulook';
  String get dailyReminderTitleVideos =>
      isVi ? '🎬 Tổng kết ngày cùng Fulook' : '🎬 Daily Recap with Fulook';

  String dailyReminderBodyBoth(int photos, int videos) => isVi
      ? 'Hôm nay bạn đã lưu lại $photos ảnh và $videos video thật đáng nhớ! Mở Fulook xem lại nhé 💛'
      : 'You saved $photos photo${photos == 1 ? '' : 's'} and $videos video${videos == 1 ? '' : 's'} today! Open Fulook to review them 💛';

  String dailyReminderBodyPhotos(int photos) => isVi
      ? 'Hôm nay bạn đã chụp $photos bức ảnh cùng Fulook! Xem lại những khoảnh khắc vừa lưu nhé ✨'
      : 'You captured $photos photo${photos == 1 ? '' : 's'} with Fulook today! Tap to review your moments ✨';

  String dailyReminderBodyVideos(int videos) => isVi
      ? 'Hôm nay bạn đã quay $videos video cùng Fulook! Mở lại để xem thành quả hôm nay nhé ✨'
      : 'You recorded $videos video${videos == 1 ? '' : 's'} with Fulook today! Tap to review your clips ✨';

  String dailyReminderTitleWeather(String emoji, String ddMm) => isVi
      ? '$emoji Dự báo ngày mai ($ddMm)'
      : '$emoji Tomorrow’s Weather ($ddMm)';

  String dailyReminderBodyWeather({
    required String ddMm,
    String? placeName,
    required int tempMinC,
    required int tempMaxC,
    required String descriptionLower,
    required int precipProbability,
    required String tip,
  }) {
    if (isVi) {
      final placeSuffix = (placeName != null && placeName.isNotEmpty)
          ? ' tại $placeName'
          : '';
      return 'Dự báo ngày mai ($ddMm)$placeSuffix: $tempMinC°C – $tempMaxC°C, $descriptionLower, khả năng mưa $precipProbability%. $tip';
    }
    final placeSuffix = (placeName != null && placeName.isNotEmpty)
        ? ' in $placeName'
        : '';
    return 'Tomorrow ($ddMm)$placeSuffix: $tempMinC°C – $tempMaxC°C, $descriptionLower, $precipProbability% chance of rain. $tip';
  }

  String get dailyReminderTitleFallback =>
      isVi ? '🌙 Buổi tối vui vẻ cùng Fulook' : '🌙 Good evening from Fulook';
  String get dailyReminderBodyFallback => isVi
      ? 'Hôm nay bạn chưa chụp ảnh hay quay video nào. Nếu có khoảnh khắc đẹp trước khi nghỉ ngơi, nhớ mở Fulook lưu lại nhé ✨'
      : 'You haven’t captured any photos or videos today. If there’s a moment worth keeping before rest, open Fulook to save it ✨';

  String describeWmoCode(int code) {
    if (isVi) {
      if (code == 0) return 'Trời quang nắng đẹp';
      if (code == 1) return 'Ít mây, nắng nhẹ';
      if (code == 2) return 'Có mây rải rác';
      if (code == 3) return 'Nhiều mây';
      if (code == 45 || code == 48) return 'Có sương mù';
      if (code == 51 || code == 53 || code == 55) return 'Mưa phùn nhẹ';
      if (code == 56 || code == 57) return 'Mưa phùn lạnh';
      if (code == 61 || code == 63) return 'Có mưa vừa';
      if (code == 65) return 'Mưa to';
      if (code == 66 || code == 67) return 'Mưa lạnh';
      if (code >= 71 && code <= 77) return 'Có tuyết rơi';
      if (code >= 80 && code <= 82) return 'Mưa rào rải rác';
      if (code == 85 || code == 86) return 'Mưa tuyết';
      if (code == 95) return 'Có giông';
      if (code == 96 || code == 99) return 'Mưa giông kèm gió mạnh';
      return 'Thời tiết chuyển biến';
    }
    if (code == 0) return 'Clear and sunny';
    if (code == 1) return 'Mostly clear';
    if (code == 2) return 'Partly cloudy';
    if (code == 3) return 'Overcast';
    if (code == 45 || code == 48) return 'Foggy';
    if (code == 51 || code == 53 || code == 55) return 'Light drizzle';
    if (code == 56 || code == 57) return 'Freezing drizzle';
    if (code == 61 || code == 63) return 'Moderate rain';
    if (code == 65) return 'Heavy rain';
    if (code == 66 || code == 67) return 'Freezing rain';
    if (code >= 71 && code <= 77) return 'Snowfall';
    if (code >= 80 && code <= 82) return 'Rain showers';
    if (code == 85 || code == 86) return 'Snow showers';
    if (code == 95) return 'Thunderstorm';
    if (code == 96 || code == 99) return 'Thunderstorm with gusts';
    return 'Changing weather';
  }

  String zaloWeatherTip({
    required int code,
    required int precipProbability,
    required double tempMinC,
    required double tempMaxC,
  }) {
    if (isVi) {
      if (code >= 95) {
        return 'Mai có khả năng giông ($precipProbability%), ra ngoài nhớ mang áo mưa và tránh đứng dưới cây cao nhé!';
      }
      if (precipProbability >= 60 ||
          (code >= 61 && code <= 67) ||
          (code >= 80 && code <= 82)) {
        return 'Khả năng mưa $precipProbability%, nhớ bỏ sẵn ô/áo mưa trong túi trước khi đi làm nhé!';
      }
      if (precipProbability >= 35 || (code >= 51 && code <= 57)) {
        return 'Có thể có mưa nhẹ ($precipProbability%), mang theo chiếc ô nhỏ cho yên tâm nha!';
      }
      if (tempMinC <= 16) {
        return 'Sáng sớm khá lạnh (${tempMinC.round()}°C), nhớ mặc thêm áo ấm nhé!';
      }
      if (tempMaxC >= 34) {
        return 'Trời khá nắng nóng (tới ${tempMaxC.round()}°C), nhớ uống đủ nước và chống nắng nha!';
      }
      if (code == 0 || code == 1) {
        return 'Thời tiết đẹp lý tưởng để ra ngoài và lưu lại vài khoảnh khắc cùng Fulook đó!';
      }
      return 'Chúc bạn ngày mai thật nhiều năng lượng và đừng quên lưu lại khoảnh khắc đẹp nhé!';
    }

    if (code >= 95) {
      return 'Thunderstorms possible ($precipProbability%) — pack rain gear and stay safe outdoors!';
    }
    if (precipProbability >= 60 ||
        (code >= 61 && code <= 67) ||
        (code >= 80 && code <= 82)) {
      return 'Rain chance is $precipProbability% — toss an umbrella in your bag before heading out!';
    }
    if (precipProbability >= 35 || (code >= 51 && code <= 57)) {
      return 'Light rain possible ($precipProbability%) — a compact umbrella will come in handy!';
    }
    if (tempMinC <= 16) {
      return 'Chilly morning (${tempMinC.round()}°C) — remember to wear a warm layer!';
    }
    if (tempMaxC >= 34) {
      return 'Hot day ahead (up to ${tempMaxC.round()}°C) — stay hydrated and use sun protection!';
    }
    if (code == 0 || code == 1) {
      return 'Great weather to step outside and capture a few moments with Fulook!';
    }
    return 'Wishing you a great day tomorrow — don’t forget to capture your favorite moments!';
  }

  // ---------------------------------------------------------------------------
  // Settings / Reminder Card / Screen Titles
  // ---------------------------------------------------------------------------
  String get settingsTitle => tr('Cài đặt', 'Settings');
  String get cameraLabel => tr('Máy ảnh', 'Camera');
  String get galleryTitle => tr('Thư viện', 'Gallery');
  String get stampStudioTitle => tr('Xưởng Tem', 'Stamp Studio');
  String get scanReviewTitle => tr('Quét tài liệu', 'Document Scan');
  String get reportTitle => tr('Báo cáo PDF', 'PDF Report');
  String get offlineHubTitle => tr('Trung tâm Ngoại tuyến', 'Offline Hub');
  String get proTitle => isVi ? 'Fulook Pro' : 'Fulook Pro';
  String get onboardingTitle =>
      isVi ? 'Chào mừng đến với Fulook' : 'Welcome to Fulook';

  String get dailyReminderSectionTitle =>
      isVi ? 'Nhắc nhở thông minh 21:00' : 'Smart 9:00 PM Reminder';
  String get dailyReminderToggleTitle =>
      isVi ? 'Thông báo hằng ngày lúc 21:00' : 'Daily 9:00 PM notification';
  String get dailyReminderToggleSubtitle => isVi
      ? 'Tổng kết ảnh/video trong ngày hoặc dự báo thời tiết ngày mai'
      : 'Daily capture summary or tomorrow’s weather forecast';
  String get dailyReminderPreviewButton => isVi ? 'Xem trước' : 'Preview';
  String dailyReminderTodayStats(int photos, int videos) => isVi
      ? 'Hôm nay: $photos ảnh • $videos video'
      : 'Today: $photos photo${photos == 1 ? '' : 's'} • $videos video${videos == 1 ? '' : 's'}';
  String get dailyReminderExactAlarmOk =>
      isVi ? 'Báo thức chính xác: Đã bật' : 'Exact alarm: Enabled';
  String get dailyReminderExactAlarmNeeded =>
      isVi ? 'Báo thức chính xác: Cần cấp quyền' : 'Exact alarm: Permission needed';
  String get dailyReminderBatteryOk =>
      isVi ? 'Pin nền: Không hạn chế' : 'Background battery: Unrestricted';
  String get dailyReminderBatteryNeeded =>
      isVi ? 'Pin nền: Đang bị tối ưu hóa' : 'Background battery: Restricted';
  String get dailyReminderNotifOff =>
      isVi ? 'Thông báo đang tắt' : 'Notifications disabled';
}

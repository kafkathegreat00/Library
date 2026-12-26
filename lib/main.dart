import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const base = 'https://www.ebanglalibrary.com';
const homeUrl = '$base/?post_type=sfwd-courses';

class Book {
  String title, url;
  String? author, cover;
  Book(String t, this.url, this.cover) : title = t.trim() {
    for (final sep in [' – ', ' — ', ' - ']) {
      final i = title.lastIndexOf(sep);
      if (i > 0 && i < title.length - sep.length) {
        author = title.substring(i + sep.length).trim();
        title = title.substring(0, i).trim();
        break;
      }
    }
  }
  String get full => author == null ? title : '$title – $author';
  Map<String, dynamic> toJson() => {'t': full, 'u': url, 'c': cover};
  static Book fromJson(Map<String, dynamic> j) => Book(j['t'] ?? '', j['u'] ?? '', j['c']);
}

class Article {
  String title = '', author = '';
  String? cover, nextPart, prevPart;
  List<String> paras = [];
  List<Book> parts = [];
}

class Settings extends ChangeNotifier {
  SharedPreferences? p;
  String theme = 'light'; // light dark sepia
  int accent = 0xFFD96C27;
  bool serif = true;
  double fontSize = 19, lineHeight = 1.75;
  String layout = 'list'; // list grid compact
  String align = 'left'; // left center justify
  Future<void> load() async {
    p = await SharedPreferences.getInstance();
    theme = p!.getString('theme') ?? 'light';
    accent = p!.getInt('accent') ?? accent;
    serif = p!.getBool('serif') ?? true;
    fontSize = p!.getDouble('fontSize') ?? 19;
    lineHeight = p!.getDouble('lineHeight') ?? 1.75;
    layout = p!.getString('layout') ?? 'list';
    align = p!.getString('align') ?? 'left';
    notifyListeners();
  }
  void set(void Function() f) {
    f();
    p?.setString('theme', theme); p?.setInt('accent', accent);
    p?.setBool('serif', serif); p?.setDouble('fontSize', fontSize);
    p?.setDouble('lineHeight', lineHeight); p?.setString('layout', layout);
    p?.setString('align', align);
    notifyListeners();
  }
  bool get dark => theme == 'dark';
  Color get bg => theme == 'dark' ? const Color(0xFF121110) : theme == 'sepia' ? const Color(0xFFF3E9D7) : const Color(0xFFF7F7F5);
  Color get surface => theme == 'dark' ? const Color(0xFF1D1B19) : theme == 'sepia' ? const Color(0xFFFBF4E6) : Colors.white;
  Color get ink => theme == 'dark' ? const Color(0xFFF2EDE6) : const Color(0xFF1D1A17);
  Color get muted => theme == 'dark' ? const Color(0xFFA89F94) : const Color(0xFF7A736A);
  Color get line => theme == 'dark' ? const Color(0xFF2E2A26) : const Color(0xFFE7E2DA);
  Color get acc => Color(accent);
  TextAlign get textAlign => align == 'center' ? TextAlign.center : align == 'justify' ? TextAlign.justify : TextAlign.left;
}

final settings = Settings();

String decodeHtml(String s) => s
    .replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#039;', "'")
    .replaceAll('&apos;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ').replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      try { return String.fromCharCode(int.parse(m.group(1)!)); } catch (_) { return ''; }
    });
String stripTags(String s) => decodeHtml(s.replaceAll(RegExp(r'<[^>]+>'), ' '))
    .replaceAll(RegExp(r'\s+'), ' ').trim();
String? attr(String tag, String name) {
  final m = RegExp('$name\\s*=\\s*"([^"]*)"', caseSensitive: false).firstMatch(tag);
  return m == null ? null : decodeHtml(m.group(1)!);
}
String abs(String? href) {
  if (href == null) return '';
  href = href.trim();
  if (href.startsWith('//')) return 'https:$href';
  if (href.startsWith('/')) return '$base$href';
  return href;
}
String? cleanBookUrl(String? u) {
  if (u == null) return null;
  u = abs(decodeHtml(u)).split('#')[0].split('?')[0];
  if (!u.startsWith('$base/books/')) return null;
  final rest = u.substring('$base/books/'.length);
  if (rest.isEmpty || rest.startsWith('page/')) return null;
  return u;
}
String? coverOf(String block) {
  for (final m in RegExp(r'<img\b[^>]*>', caseSensitive: false).allMatches(block)) {
    final tag = m.group(0)!;
    var c = attr(tag, 'data-src') ?? attr(tag, 'data-lazy-src');
    if (c == null) { final src = attr(tag, 'src'); if (src != null && !src.startsWith('data:')) c = src; }
    if (c != null && !c.startsWith('data:')) return abs(c);
  }
  final sm = RegExp(r'<source\b[^>]*srcset\s*=\s*"([^\s"]+)', caseSensitive: false).firstMatch(block);
  return sm == null ? null : abs(decodeHtml(sm.group(1)!));
}
void addBook(Map<String, Book> map, String? url, String? title, String? cover) {
  final u = cleanBookUrl(url);
  if (u == null || title == null) return;
  title = stripTags(title);
  if (title.length < 2) return;
  final old = map[u];
  if (old == null) { map[u] = Book(title, u, cover); return; }
  if (old.cover == null && cover != null) old.cover = cover;
  if (title.length > old.full.length) map[u] = Book(title, u, old.cover ?? cover);
}
List<Book> parseBooks(String html) {
  final map = <String, Book>{};
  final starts = RegExp(r'<div\b[^>]*class="[^"]*\bfwpl-result\b[^"]*"[^>]*>', caseSensitive: false)
      .allMatches(html).map((m) => m.start).toList();
  for (var i = 0; i < starts.length; i++) {
    final from = starts[i];
    final to = i + 1 < starts.length ? starts[i + 1] : (from + 4000).clamp(0, html.length);
    final block = html.substring(from, to);
    String? url; var title = '';
    for (final lm in RegExp(r'<a\b[^>]*href\s*=\s*"([^"]+/books/[^"]+)"[^>]*>(.*?)</a>', caseSensitive: false, dotAll: true).allMatches(block)) {
      final u = cleanBookUrl(lm.group(1)); if (u == null) continue;
      url ??= u;
      final t = stripTags(lm.group(2)!);
      if (t.length > title.length) title = t;
    }
    if (title.isEmpty) {
      final im = RegExp(r'<img\b[^>]*>', caseSensitive: false).firstMatch(block);
      if (im != null) title = attr(im.group(0)!, 'alt') ?? '';
    }
    addBook(map, url, title, coverOf(block));
  }
  if (map.isNotEmpty) return map.values.toList();
  for (final am in RegExp(r'<article\b[^>]*>.*?</article>', caseSensitive: false, dotAll: true).allMatches(html)) {
    final block = am.group(0)!;
    final open = block.substring(0, block.indexOf('>') + 1);
    if (open.contains('entry-single') || open.contains('type-page')) continue;
    var title = attr(open, 'aria-label');
    String? url;
    final tm = RegExp(r'<a\b[^>]*class="[^"]*entry-title-link[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>', caseSensitive: false, dotAll: true).firstMatch(block);
    if (tm != null) { url = tm.group(1); title ??= stripTags(tm.group(2)!); }
    if (url == null) {
      final lm = RegExp(r'<a\b[^>]*href\s*=\s*"([^"]+/books/[^"]+)"', caseSensitive: false).firstMatch(block);
      if (lm != null) url = lm.group(1);
    }
    if (title == null || title.isEmpty) {
      final im = RegExp(r'<img\b[^>]*>', caseSensitive: false).firstMatch(block);
      if (im != null) title = attr(im.group(0)!, 'alt');
    }
    addBook(map, url, title, coverOf(block));
  }
  if (map.isNotEmpty) return map.values.toList();
  for (final lm in RegExp(r'<a\b[^>]*href\s*=\s*"([^"]+/books/[^"]+)"[^>]*>(.*?)</a>', caseSensitive: false, dotAll: true).allMatches(html)) {
    var t = stripTags(lm.group(2)!);
    if (t.isEmpty) {
      final im = RegExp(r'<img\b[^>]*>', caseSensitive: false).firstMatch(lm.group(2)!);
      if (im != null) t = attr(im.group(0)!, 'alt') ?? '';
    }
    addBook(map, lm.group(1), t, coverOf(lm.group(2)!));
  }
  return map.values.toList();
}
String? nextPageUrl(String html, String current) {
  var m = RegExp(r'''<link[^>]*rel=["']next["'][^>]*href=["']([^"']+)["']''', caseSensitive: false).firstMatch(html);
  if (m != null) return abs(decodeHtml(m.group(1)!));
  m = RegExp(r'''<link[^>]*href=["']([^"']+)["'][^>]*rel=["']next["']''', caseSensitive: false).firstMatch(html);
  if (m != null) return abs(decodeHtml(m.group(1)!));
  m = RegExp(r'<a\b[^>]*class="[^"]*next[^"]*"[^>]*href="([^"]+)"', caseSensitive: false).firstMatch(html);
  if (m != null) return abs(decodeHtml(m.group(1)!));
  m = RegExp(r'<a\b[^>]*href="([^"]+)"[^>]*class="[^"]*next[^"]*"', caseSensitive: false).firstMatch(html);
  if (m != null) return abs(decodeHtml(m.group(1)!));
  return null;
}
String? divByClass(String html, String cls) {
  final m = RegExp('<div\\b[^>]*class="[^"]*\\b$cls\\b[^"]*"[^>]*>', caseSensitive: false).firstMatch(html);
  if (m == null) return null;
  final start = m.end; var depth = 1;
  for (final tm in RegExp(r'<(/?)div\b[^>]*?(/?)>', caseSensitive: false).allMatches(html.substring(start))) {
    if (tm.group(1) == '/') { if (--depth == 0) return html.substring(start, start + tm.start); }
    else if (tm.group(2) != '/') depth++;
  }
  return html.substring(start);
}
Article parseArticle(String html, String url) {
  final a = Article();
  final h1 = RegExp(r'<h1\b[^>]*>(.*?)</h1>', caseSensitive: false, dotAll: true).firstMatch(html);
  a.title = h1 != null ? stripTags(h1.group(1)!) : '';
  if (a.title.isEmpty) {
    final m = RegExp(r'<meta[^>]*property="og:title"[^>]*content="([^"]+)"', caseSensitive: false).firstMatch(html);
    if (m != null) a.title = decodeHtml(m.group(1)!);
  }
  final parts = <String, Book>{};
  for (final lm in RegExp(r'<a\b[^>]*href\s*=\s*"([^"]+/lessons/[^"#]+)"[^>]*>(.*?)</a>', caseSensitive: false, dotAll: true).allMatches(html)) {
    final u = abs(decodeHtml(lm.group(1)!)).split('#')[0].split('?')[0];
    final t = stripTags(lm.group(2)!);
    if (t.isEmpty || parts.containsKey(u) || parts.length >= 300) continue;
    parts[u] = Book(t, u, null);
  }
  a.parts = parts.values.toList();
  final cur = url.split('#')[0].split('?')[0];
  for (var i = 0; i < a.parts.length; i++) {
    if (a.parts[i].url == cur) {
      if (i + 1 < a.parts.length) a.nextPart = a.parts[i + 1].url;
      if (i > 0) a.prevPart = a.parts[i - 1].url;
    }
  }
  final og = RegExp(r'<meta[^>]*property="og:image"[^>]*content="([^"]+)"', caseSensitive: false).firstMatch(html);
  if (og != null) a.cover = abs(decodeHtml(og.group(1)!));
  a.title = a.title.replaceAll(RegExp(r'\s*[-–—|]\s*eBangla Library\s*$', caseSensitive: false), '').trim();
  final split = Book(a.title, url, null);
  a.title = split.title; a.author = split.author ?? '';
  var body = divByClass(html, 'ld-tab-content') ?? divByClass(html, 'entry-content-single') ??
      divByClass(html, 'entry-content') ?? html;
  for (final tag in ['script', 'style', 'nav', 'header', 'footer', 'form', 'button', 'ins', 'iframe']) {
    body = body.replaceAll(RegExp('<$tag\\b.*?</$tag>', caseSensitive: false, dotAll: true), ' ');
  }
  for (final pm in RegExp(r'<(p|h2|h3|h4|blockquote|li)\b[^>]*>(.*?)</\1>', caseSensitive: false, dotAll: true).allMatches(body)) {
    final t = stripTags(pm.group(2)!);
    if (t.length < 2 || t == a.title || t == 'Book Content' || t == 'Bookmark') continue;
    final low = t.toLowerCase();
    if (low.startsWith('share') || low.contains('ebanglalibrary.com') || low.startsWith('source:')) continue;
    a.paras.add(pm.group(1)!.startsWith('h') ? '\u0001$t' : t);
  }
  return a;
}
Future<String> fetchHtml(String url) async {
  final r = await http.get(Uri.parse(url), headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android) Library/3.0'})
      .timeout(const Duration(seconds: 35));
  if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
  return utf8.decode(r.bodyBytes, allowMalformed: true);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await settings.load();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(animation: settings, builder: (_, __) {
      final s = settings;
      SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
        statusBarColor: s.bg,
        statusBarIconBrightness: s.dark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: s.bg,
        systemNavigationBarIconBrightness: s.dark ? Brightness.light : Brightness.dark,
      ));
      return MaterialApp(
        title: 'Library', debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true, fontFamily: 'HindSiliguri',
          scaffoldBackgroundColor: s.bg, canvasColor: s.bg,
          colorScheme: ColorScheme(
            brightness: s.dark ? Brightness.dark : Brightness.light,
            primary: s.acc, onPrimary: Colors.white,
            secondary: s.acc, onSecondary: Colors.white,
            error: Colors.red, onError: Colors.white,
            surface: s.surface, onSurface: s.ink,
          ),
          appBarTheme: AppBarTheme(backgroundColor: s.bg, foregroundColor: s.ink, elevation: 0, scrolledUnderElevation: 0),
          dividerColor: s.line,
          filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(backgroundColor: s.acc, foregroundColor: Colors.white)),
          outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(foregroundColor: s.ink, side: BorderSide(color: s.line))),
          sliderTheme: SliderThemeData(activeTrackColor: s.acc, thumbColor: s.acc),
        ),
        home: const Splash(),
      );
    });
  }
}

class Splash extends StatefulWidget {
  const Splash({super.key});
  @override State<Splash> createState() => _SplashState();
}
class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
  @override void initState() {
    super.initState();
    Timer(const Duration(milliseconds: 1250), () {
      if (mounted) Navigator.of(context).pushReplacement(PageRouteBuilder(
        pageBuilder: (_, a, __) => const Home(),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 280)));
    });
  }
  @override void dispose() { c.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) {
    final s = settings;
    return Scaffold(backgroundColor: s.bg, body: GestureDetector(
      onTap: () => Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const Home())),
      child: Center(child: FadeTransition(opacity: CurvedAnimation(parent: c, curve: Curves.easeOut),
        child: SlideTransition(position: Tween(begin: const Offset(0, .06), end: Offset.zero).animate(c),
          child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
            Text('Library', style: TextStyle(fontSize: 42, fontWeight: FontWeight.w700, color: s.ink, letterSpacing: -.5)),
            const SizedBox(width: 6),
            ScaleTransition(scale: CurvedAnimation(parent: c, curve: Curves.elasticOut),
              child: Container(width: 13, height: 13, decoration: BoxDecoration(color: s.acc, shape: BoxShape.circle))),
          ]))))));
  }
}

const genres = <List<String>>[
  ['সব বই', ''], ['উপন্যাস', '/genres/%E0%A6%AC%E0%A6%BE%E0%A6%82%E0%A6%B2%E0%A6%BE-%E0%A6%89%E0%A6%AA%E0%A6%A8%E0%A7%8D%E0%A6%AF%E0%A6%BE%E0%A6%B8/'],
  ['গল্প', '/genres/%E0%A6%AC%E0%A6%BE%E0%A6%82%E0%A6%B2%E0%A6%BE-%E0%A6%97%E0%A6%B2%E0%A7%8D%E0%A6%AA/'],
  ['কবিতা', '/genres/%E0%A6%AC%E0%A6%BE%E0%A6%82%E0%A6%B2%E0%A6%BE-%E0%A6%95%E0%A6%AC%E0%A6%BF%E0%A6%A4%E0%A6%BE/'],
  ['গোয়েন্দা', '/genres/%E0%A6%97%E0%A7%8B%E0%A7%9F%E0%A7%87%E0%A6%A8%E0%A7%8D%E0%A6%A6%E0%A6%BE-%E0%A6%A1%E0%A6%BF%E0%A6%9F%E0%A7%87%E0%A6%95%E0%A6%9F%E0%A6%BF%E0%A6%AD/'],
  ['থ্রিলার', '/genres/%E0%A6%A5%E0%A7%8D%E0%A6%B0%E0%A6%BF%E0%A6%B2%E0%A6%BE%E0%A6%B0-%E0%A6%B0%E0%A6%B9%E0%A6%B8%E0%A7%8D%E0%A6%AF-%E0%A6%B0%E0%A7%8B%E0%A6%AE%E0%A6%BE%E0%A6%9E%E0%A7%8D%E0%A6%9A-%E0%A6%85%E0%A7%8D%E0%A6%AF%E0%A6%BE%E0%A6%A1%E0%A6%AD%E0%A7%87%E0%A6%9E%E0%A7%8D%E0%A6%9A%E0%A6%BE%E0%A6%B0/'],
  ['কিশোর', '/genres/%E0%A6%95%E0%A6%BF%E0%A6%B6%E0%A7%8B%E0%A6%B0-%E0%A6%B8%E0%A6%BE%E0%A6%B9%E0%A6%BF%E0%A6%A4%E0%A7%8D%E0%A6%AF/'],
  ['ইসলামিক', '/genres/%E0%A6%87%E0%A6%B8%E0%A6%B2%E0%A6%BE%E0%A6%AE%E0%A6%BF%E0%A6%95-%E0%A6%AC%E0%A6%87/'],
  ['ইতিহাস', '/genres/%E0%A6%87%E0%A6%A4%E0%A6%BF%E0%A6%B9%E0%A6%BE%E0%A6%B8-%E0%A6%93-%E0%A6%B8%E0%A6%82%E0%A6%B8%E0%A7%83%E0%A6%A4%E0%A6%BF/'],
  ["Editor's Choice", '/genres/editors-choice/'],
];

class Home extends StatefulWidget {
  const Home({super.key});
  @override State<Home> createState() => _HomeState();
}
class _HomeState extends State<Home> {
  final books = <Book>[]; final seen = <String>{};
  String? next; bool loading = true, moreLoading = false; String? error;
  int genre = 0; String mode = 'books'; // books saved notes
  final searchCtrl = TextEditingController();
  final scroll = ScrollController();
  List<Book> saved = []; List<Map<String, dynamic>> notes = [];
  Map<String, dynamic>? continueBook;

  @override void initState() {
    super.initState();
    scroll.addListener(() {
      if (scroll.position.pixels > scroll.position.maxScrollExtent - 600) loadMore();
    });
    loadLocal(); load(homeUrl);
  }
  @override void dispose() { scroll.dispose(); searchCtrl.dispose(); super.dispose(); }
  Future<void> loadLocal() async {
    final p = settings.p!;
    saved = (jsonDecode(p.getString('saved') ?? '[]') as List).map((e) => Book.fromJson(e)).toList();
    notes = (jsonDecode(p.getString('notes') ?? '[]') as List).cast<Map<String, dynamic>>();
    final c = p.getString('continue');
    continueBook = c == null ? null : jsonDecode(c);
    if (mounted) setState(() {});
  }
  Future<void> load(String url) async {
    setState(() { loading = true; error = null; books.clear(); seen.clear(); next = null; });
    try {
      final html = await fetchHtml(url);
      final list = parseBooks(html);
      for (final b in list) if (seen.add(b.url)) books.add(b);
      next = nextPageUrl(html, url);
      if (books.isEmpty) error = 'বই পাওয়া যায়নি';
    } catch (e) { error = 'লোড হয়নি। আবার চেষ্টা করো।'; }
    if (mounted) setState(() => loading = false);
  }
  Future<void> loadMore() async {
    if (moreLoading || loading || next == null || mode != 'books') return;
    setState(() => moreLoading = true);
    try {
      var url = next!; var added = 0; var guard = 0;
      while (added == 0 && url.isNotEmpty && guard++ < 4) {
        final html = await fetchHtml(url);
        for (final b in parseBooks(html)) if (seen.add(b.url)) { books.add(b); added++; }
        url = nextPageUrl(html, url) ?? '';
      }
      next = url.isEmpty ? null : url;
    } catch (_) {}
    if (mounted) setState(() => moreLoading = false);
  }
  void search(String q) {
    q = q.trim(); if (q.isEmpty) return;
    mode = 'books';
    load('$base/?s=${Uri.encodeQueryComponent(q)}&post_type=sfwd-courses');
  }
  @override Widget build(BuildContext context) {
    final s = settings;
    return AnimatedBuilder(animation: s, builder: (_, __) => Scaffold(
      backgroundColor: s.bg,
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 14, 12, 8), child: Row(children: [
          Text('Library', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: s.ink, letterSpacing: -.4)),
          const SizedBox(width: 5),
          Container(width: 9, height: 9, decoration: BoxDecoration(color: s.acc, shape: BoxShape.circle)),
          const Spacer(),
          IconButton(tooltip: 'Customize', icon: Icon(Icons.tune, color: s.ink),
            onPressed: () => showCustomize(context)),
          IconButton(tooltip: 'Dark', icon: Icon(s.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: s.ink),
            onPressed: () => s.set(() => s.theme = s.dark ? 'light' : 'dark')),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 10), child: TextField(
          controller: searchCtrl, textInputAction: TextInputAction.search, onSubmitted: search,
          style: TextStyle(color: s.ink),
          decoration: InputDecoration(hintText: 'বই / লেখক খুঁজো', hintStyle: TextStyle(color: s.muted),
            prefixIcon: Icon(Icons.search, color: s.muted), filled: true, fillColor: s.surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: s.line)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: s.line)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: s.acc)),
            contentPadding: const EdgeInsets.symmetric(vertical: 13)),
        )),
        SizedBox(height: 42, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
          chip('★ Saved · ${saved.length}', mode == 'saved', () => setState(() => mode = 'saved')),
          chip('✎ Notes · ${notes.length}', mode == 'notes', () => setState(() => mode = 'notes')),
          for (var i = 0; i < genres.length; i++)
            chip(genres[i][0], mode == 'books' && genre == i, () {
              setState(() { mode = 'books'; genre = i; });
              load(genres[i][1].isEmpty ? homeUrl : '$base${genres[i][1]}');
            }),
        ])),
        if (continueBook != null && mode == 'books')
          Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => openBook(Book(continueBook!['t'] ?? '', continueBook!['u'] ?? '', continueBook!['c'])),
            child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: s.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: s.line)),
              child: Row(children: [
                Icon(Icons.play_arrow_rounded, color: s.acc, size: 20), const SizedBox(width: 8),
                Expanded(child: Text('যেখানে ছিলে · ${continueBook!['t'] ?? ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: s.ink, fontWeight: FontWeight.w600))),
              ])))),
        Expanded(child: body()),
      ])),
    ));
  }
  Widget chip(String label, bool active, VoidCallback onTap) {
    final s = settings;
    return Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(
      label: Text(label), selected: active, onSelected: (_) => onTap(),
      selectedColor: s.acc, backgroundColor: s.surface,
      labelStyle: TextStyle(color: active ? Colors.white : s.ink, fontWeight: FontWeight.w600),
      side: BorderSide(color: active ? s.acc : s.line), showCheckmark: false,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ));
  }
  Widget body() {
    final s = settings;
    if (mode == 'saved') {
      if (saved.isEmpty) return empty('Saved বই নেই');
      return bookList(saved, savedMode: true);
    }
    if (mode == 'notes') {
      if (notes.isEmpty) return empty('Note নেই');
      return ListView.separated(padding: const EdgeInsets.all(20), itemCount: notes.length,
        separatorBuilder: (_, __) => Divider(color: s.line),
        itemBuilder: (_, i) {
          final n = notes[i];
          return ListTile(contentPadding: EdgeInsets.zero,
            title: Text(n['text'] ?? '', style: TextStyle(color: s.ink)),
            subtitle: Text(n['book'] ?? '', style: TextStyle(color: s.muted)),
            onTap: () => openBook(Book(n['book'] ?? '', n['url'] ?? '', null)),
            onLongPress: () async {
              notes.removeAt(i);
              await settings.p!.setString('notes', jsonEncode(notes));
              setState(() {});
            });
        });
    }
    if (loading) return ListView.builder(padding: const EdgeInsets.all(20), itemCount: 7,
      itemBuilder: (_, __) => Padding(padding: const EdgeInsets.only(bottom: 22), child: Row(children: [
        Container(width: 64, height: 96, decoration: BoxDecoration(color: s.line, borderRadius: BorderRadius.circular(10))),
        const SizedBox(width: 16),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(height: 16, color: s.line), const SizedBox(height: 10),
          Container(height: 13, width: 120, color: s.line),
        ])),
      ])));
    if (error != null && books.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(error!, style: TextStyle(color: s.muted)), const SizedBox(height: 14),
      FilledButton(onPressed: () => load(homeUrl), child: const Text('আবার')),
    ]));
    return bookList(books);
  }
  Widget empty(String t) => Center(child: Text(t, style: TextStyle(color: settings.muted, fontSize: 16)));
  Widget bookList(List<Book> list, {bool savedMode = false}) {
    final s = settings;
    if (s.layout == 'grid') {
      return GridView.builder(controller: savedMode ? null : scroll,
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 30),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3, crossAxisSpacing: 14, mainAxisSpacing: 18, childAspectRatio: .52),
        itemCount: list.length + (!savedMode && next != null ? 1 : 0),
        itemBuilder: (_, i) {
          if (i >= list.length) return moreButton();
          final b = list[i];
          return InkWell(onTap: () => openBook(b), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: cover(b, double.infinity, double.infinity)),
            const SizedBox(height: 7),
            Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: s.ink, fontWeight: FontWeight.w600, height: 1.25)),
            if (b.author != null) Text(b.author!, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: s.muted, fontSize: 12)),
          ]));
        });
    }
    final compact = s.layout == 'compact';
    return ListView.separated(controller: savedMode ? null : scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
      itemCount: list.length + (!savedMode && next != null ? 1 : 0),
      separatorBuilder: (_, __) => Divider(color: s.line, indent: compact ? 0 : 92),
      itemBuilder: (_, i) {
        if (i >= list.length) return moreButton();
        final b = list[i];
        return InkWell(onTap: () => openBook(b), child: Padding(
          padding: EdgeInsets.symmetric(vertical: compact ? 8 : 13),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (!compact) ...[cover(b, 76, 114), const SizedBox(width: 16)],
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: s.ink, fontSize: compact ? 16 : 18, fontWeight: FontWeight.w600, height: 1.3)),
              if (b.author != null) ...[
                const SizedBox(height: 5),
                Text(b.author!, style: TextStyle(color: s.muted, fontSize: 14)),
              ],
            ])),
            Icon(Icons.chevron_right, color: s.muted),
          ])));
      });
  }
  Widget moreButton() => Padding(padding: const EdgeInsets.symmetric(vertical: 18),
    child: Center(child: moreLoading
      ? CircularProgressIndicator(color: settings.acc)
      : OutlinedButton(onPressed: loadMore, child: const Text('আরও বই'))));
  Widget cover(Book b, double w, double h) {
    final s = settings;
    return ClipRRect(borderRadius: BorderRadius.circular(10),
      child: Container(width: w, height: h, color: s.line,
        child: b.cover == null ? Icon(Icons.menu_book_outlined, color: s.muted)
          : Image.network(b.cover!, fit: BoxFit.cover, cacheWidth: 220,
              errorBuilder: (_, __, ___) => Icon(Icons.menu_book_outlined, color: s.muted))));
  }
  Future<void> openBook(Book b) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => Reader(book: b)));
    loadLocal();
  }
}

class Reader extends StatefulWidget {
  final Book book;
  const Reader({super.key, required this.book});
  @override State<Reader> createState() => _ReaderState();
}
class _ReaderState extends State<Reader> {
  Article? art; bool loading = true; String? error; late String url;
  final scroll = ScrollController();
  @override void initState() { super.initState(); url = widget.book.url; load(url); }
  @override void dispose() { scroll.dispose(); super.dispose(); }
  Future<void> load(String u) async {
    setState(() { loading = true; error = null; url = u; });
    try {
      final html = await fetchHtml(u);
      art = parseArticle(html, u);
      final p = settings.p!;
      await p.setString('continue', jsonEncode({'t': art!.title.isEmpty ? widget.book.title : art!.title, 'u': u, 'c': art!.cover ?? widget.book.cover}));
      if (scroll.hasClients) scroll.jumpTo(0);
    } catch (e) { error = 'বইটা খোলা যায়নি। আবার চেষ্টা করো।'; }
    if (mounted) setState(() => loading = false);
  }
  Future<void> toggleSaved() async {
    final p = settings.p!;
    final list = (jsonDecode(p.getString('saved') ?? '[]') as List).map((e) => Book.fromJson(e)).toList();
    final i = list.indexWhere((b) => b.url == widget.book.url);
    if (i >= 0) { list.removeAt(i); } else { list.insert(0, widget.book); }
    await p.setString('saved', jsonEncode(list.map((b) => b.toJson()).toList()));
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(i >= 0 ? 'Saved থেকে সরানো হলো' : 'Saved')));
    }
  }
  bool get isSaved {
    final list = jsonDecode(settings.p!.getString('saved') ?? '[]') as List;
    return list.any((e) => e['u'] == widget.book.url);
  }
  Future<void> addNote(String text, {bool highlight = false}) async {
    final p = settings.p!;
    final list = (jsonDecode(p.getString('notes') ?? '[]') as List).cast<Map<String, dynamic>>();
    list.insert(0, {'text': text, 'book': art?.title ?? widget.book.title, 'url': url, 'hl': highlight});
    await p.setString('notes', jsonEncode(list));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(highlight ? 'Highlight saved' : 'Note saved')));
  }
  Future<void> noteDialog(String selected) async {
    final ctrl = TextEditingController(text: selected);
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: settings.surface,
      title: Text('Note', style: TextStyle(color: settings.ink)),
      content: TextField(controller: ctrl, maxLines: 4, autofocus: true,
        style: TextStyle(color: settings.ink),
        decoration: const InputDecoration(hintText: 'নোট লেখো')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('বাদ')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
      ]));
    if (ok == true && ctrl.text.trim().isNotEmpty) addNote(ctrl.text.trim());
  }
  @override Widget build(BuildContext context) {
    final s = settings;
    return AnimatedBuilder(animation: s, builder: (_, __) => Scaffold(
      backgroundColor: s.bg,
      appBar: AppBar(backgroundColor: s.bg, foregroundColor: s.ink, elevation: 0, scrolledUnderElevation: 0,
        actions: [
          IconButton(tooltip: 'Saved', icon: Icon(isSaved ? Icons.star : Icons.star_border, color: isSaved ? s.acc : s.ink), onPressed: toggleSaved),
          IconButton(tooltip: 'Note', icon: Icon(Icons.edit_note_outlined, color: s.ink), onPressed: () => noteDialog('')),
          IconButton(tooltip: 'Customize', icon: Icon(Icons.tune, color: s.ink), onPressed: () => showCustomize(context)),
          IconButton(tooltip: 'Dark', icon: Icon(s.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: s.ink),
            onPressed: () => s.set(() => s.theme = s.dark ? 'light' : 'dark')),
        ]),
      body: loading
        ? Center(child: CircularProgressIndicator(color: s.acc))
        : error != null
          ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(error!, style: TextStyle(color: s.muted)), const SizedBox(height: 14),
              FilledButton(onPressed: () => load(url), child: const Text('আবার')),
            ]))
          : ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 8, 24, 40), children: [
              if (art!.cover != null || widget.book.cover != null)
                Center(child: ClipRRect(borderRadius: BorderRadius.circular(14),
                  child: Image.network(art!.cover ?? widget.book.cover!, width: 150, height: 225, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink()))),
              const SizedBox(height: 22),
              Text(art!.title.isEmpty ? widget.book.title : art!.title, textAlign: TextAlign.center,
                style: TextStyle(color: s.ink, fontSize: 27, fontWeight: FontWeight.w700, height: 1.35,
                  fontFamily: s.serif ? 'NotoSerifBengali' : 'HindSiliguri')),
              if (art!.author.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
                child: Text(art!.author, textAlign: TextAlign.center, style: TextStyle(color: s.muted, fontSize: 16))),
              const SizedBox(height: 26),
              if (art!.paras.isEmpty && art!.parts.isNotEmpty)
                Text('অংশ বেছে পড়ো', style: TextStyle(color: s.muted)),
              for (final para in art!.paras)
                Padding(padding: const EdgeInsets.only(bottom: 18),
                  child: para.startsWith('\u0001')
                    ? Text(para.substring(1), textAlign: s.textAlign,
                        style: TextStyle(color: s.ink, fontSize: s.fontSize + 3, fontWeight: FontWeight.w700,
                          height: s.lineHeight, fontFamily: s.serif ? 'NotoSerifBengali' : 'HindSiliguri'))
                    : SelectableText(para, textAlign: s.textAlign,
                        style: TextStyle(color: s.ink, fontSize: s.fontSize, height: s.lineHeight,
                          fontFamily: s.serif ? 'NotoSerifBengali' : 'HindSiliguri'),
                        contextMenuBuilder: (context, state) {
                          final selected = state.textEditingValue.selection.textInside(state.textEditingValue.text);
                          return AdaptiveTextSelectionToolbar.buttonItems(
                            anchors: state.contextMenuAnchors,
                            buttonItems: [
                              ...state.contextMenuButtonItems,
                              ContextMenuButtonItem(label: 'Highlight', onPressed: () {
                                state.hideToolbar(); if (selected.trim().isNotEmpty) addNote(selected.trim(), highlight: true);
                              }),
                              ContextMenuButtonItem(label: 'Note', onPressed: () {
                                state.hideToolbar(); noteDialog(selected);
                              }),
                            ]);
                        })),
              if (art!.parts.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('অংশসমূহ', style: TextStyle(color: s.ink, fontSize: 19, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final part in art!.parts)
                  ListTile(contentPadding: EdgeInsets.zero, dense: true,
                    title: Text(part.title, style: TextStyle(
                      color: part.url == url ? s.acc : s.ink,
                      fontWeight: part.url == url ? FontWeight.w700 : FontWeight.w500)),
                    trailing: Icon(Icons.chevron_right, color: s.muted),
                    onTap: () => load(part.url)),
              ],
              const SizedBox(height: 24),
              Row(children: [
                if (art!.prevPart != null) Expanded(child: OutlinedButton(
                  onPressed: () => load(art!.prevPart!), child: const Text('আগের অংশ'))),
                if (art!.prevPart != null && art!.nextPart != null) const SizedBox(width: 12),
                if (art!.nextPart != null) Expanded(child: FilledButton(
                  onPressed: () => load(art!.nextPart!), child: const Text('পরের অংশ'))),
              ]),
              const SizedBox(height: 28),
              Text('Source: eBangla Library', textAlign: TextAlign.center,
                style: TextStyle(color: s.muted, fontSize: 12)),
            ]),
    ));
  }
}

void showCustomize(BuildContext context) {
  showModalBottomSheet(context: context, isScrollControlled: true,
    backgroundColor: settings.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => AnimatedBuilder(animation: settings, builder: (_, __) {
      final s = settings;
      Widget label(String t) => Padding(padding: const EdgeInsets.only(top: 20, bottom: 10),
        child: Text(t, style: TextStyle(color: s.ink, fontWeight: FontWeight.w700, fontSize: 16)));
      Widget seg(List<List<String>> opts, String cur, void Function(String) f) => Wrap(spacing: 8, children: [
        for (final o in opts) ChoiceChip(label: Text(o[1]), selected: cur == o[0],
          onSelected: (_) => s.set(() => f(o[0])),
          selectedColor: s.acc, backgroundColor: s.bg, showCheckmark: false,
          labelStyle: TextStyle(color: cur == o[0] ? Colors.white : s.ink, fontWeight: FontWeight.w600),
          side: BorderSide(color: cur == o[0] ? s.acc : s.line)),
      ]);
      return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(22, 10, 22, 28),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(
            color: s.line, borderRadius: BorderRadius.circular(99)))),
          const SizedBox(height: 16),
          Text('Customize', style: TextStyle(color: s.ink, fontSize: 24, fontWeight: FontWeight.w700)),
          label('Theme'),
          seg([['light', 'Light'], ['dark', 'Dark'], ['sepia', 'Sepia']], s.theme, (v) => s.theme = v),
          label('Accent'),
          Wrap(spacing: 12, children: [
            for (final c in [0xFFD96C27, 0xFF1F7A6D, 0xFF8A4FFF, 0xFFD6455B, 0xFF2F6FDE, 0xFF111111])
              InkWell(onTap: () => s.set(() => s.accent = c), child: Container(width: 40, height: 40,
                decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle,
                  border: Border.all(color: s.accent == c ? s.ink : Colors.transparent, width: 3)))),
          ]),
          label('Font'),
          seg([['serif', 'Serif'], ['sans', 'Sans']], s.serif ? 'serif' : 'sans', (v) => s.serif = v == 'serif'),
          label('Text size · ${s.fontSize.round()}'),
          Slider(value: s.fontSize, min: 15, max: 26, divisions: 11, activeColor: s.acc,
            onChanged: (v) => s.set(() => s.fontSize = v)),
          label('Line height · ${s.lineHeight.toStringAsFixed(2)}'),
          Slider(value: s.lineHeight, min: 1.35, max: 2.2, divisions: 17, activeColor: s.acc,
            onChanged: (v) => s.set(() => s.lineHeight = v)),
          label('Alignment'),
          seg([['left', 'Left'], ['center', 'Center'], ['justify', 'Justify']], s.align, (v) => s.align = v),
          label('Layout'),
          seg([['list', 'List'], ['grid', 'Grid'], ['compact', 'Compact']], s.layout, (v) => s.layout = v),
          const SizedBox(height: 12),
          Text('পড়ার নমুনা — বইয়ের পাতা এমন দেখাবে।', textAlign: s.textAlign,
            style: TextStyle(color: s.ink, fontSize: s.fontSize, height: s.lineHeight,
              fontFamily: s.serif ? 'NotoSerifBengali' : 'HindSiliguri')),
        ])));
    }));
}

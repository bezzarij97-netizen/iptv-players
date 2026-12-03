import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const IptvApp());
}

class IptvApp extends StatelessWidget {
  const IptvApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'IPTV Player',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true)
            .copyWith(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo, brightness: Brightness.dark)),
        home: const HomePage(),
      );
}

class Channel {
  final String name, url, logo, group;
  Channel(this.name, this.url, this.logo, this.group);
}

/// Lit une playlist M3U / M3U8 (format standard IPTV).
List<Channel> parseM3u(String text) {
  final out = <Channel>[];
  String? name, logo, group;
  for (final raw in const LineSplitter().convert(text)) {
    final l = raw.trim();
    if (l.startsWith('#EXTINF')) {
      name = l.contains(',') ? l.substring(l.lastIndexOf(',') + 1).trim() : 'Sans nom';
      logo = RegExp(r'tvg-logo="([^"]*)"').firstMatch(l)?.group(1) ?? '';
      group = RegExp(r'group-title="([^"]*)"').firstMatch(l)?.group(1) ?? 'Autres';
      if (group.isEmpty) group = 'Autres';
    } else if (l.isNotEmpty && !l.startsWith('#') && name != null) {
      out.add(Channel(name, l, logo ?? '', group ?? 'Autres'));
      name = null;
    }
  }
  return out;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late SharedPreferences prefs;
  List<String> playlists = []; // liens M3U enregistrés
  String? current;
  List<Channel> channels = [];
  Set<String> favs = {};
  String query = '';
  String? group;
  bool loading = false, favOnly = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    prefs = await SharedPreferences.getInstance();
    playlists = prefs.getStringList('playlists') ?? [];
    favs = (prefs.getStringList('favs') ?? []).toSet();
    current = prefs.getString('current');
    if (current != null) await _load(current!);
    setState(() {});
  }

  Future<void> _load(String url) async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 90));
      if (r.statusCode != 200) throw 'Erreur HTTP ${r.statusCode}';
      final list = parseM3u(utf8.decode(r.bodyBytes, allowMalformed: true));
      if (list.isEmpty) throw 'Aucune chaîne trouvée dans cette playlist';
      channels = list;
      current = url;
      group = null;
      await prefs.setString('current', url);
    } catch (e) {
      error = '$e';
    }
    setState(() => loading = false);
  }

  Future<void> _addPlaylist() async {
    final m3u = TextEditingController();
    final host = TextEditingController();
    final user = TextEditingController();
    final pass = TextEditingController();
    bool xtream = false;
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Ajouter une playlist'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Lien M3U')),
                  ButtonSegment(value: true, label: Text('Xtream Codes')),
                ],
                selected: {xtream},
                onSelectionChanged: (s) => setD(() => xtream = s.first),
              ),
              const SizedBox(height: 12),
              if (!xtream)
                TextField(controller: m3u, decoration: const InputDecoration(labelText: 'URL de la playlist M3U'))
              else ...[
                TextField(controller: host, decoration: const InputDecoration(labelText: 'Serveur (http://exemple.com:8080)')),
                TextField(controller: user, decoration: const InputDecoration(labelText: 'Identifiant')),
                TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Mot de passe')),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final u = xtream
                    ? '${host.text.trim().replaceAll(RegExp(r'/+$'), '')}/get.php?username=${Uri.encodeComponent(user.text.trim())}&password=${Uri.encodeComponent(pass.text.trim())}&type=m3u_plus&output=ts'
                    : m3u.text.trim();
                Navigator.pop(ctx, u);
              },
              child: const Text('Ajouter'),
            ),
          ],
        ),
      ),
    );
    if (url == null || url.isEmpty) return;
    if (!playlists.contains(url)) playlists.add(url);
    await prefs.setStringList('playlists', playlists);
    await _load(url);
  }

  void _toggleFav(Channel c) {
    setState(() => favs.contains(c.url) ? favs.remove(c.url) : favs.add(c.url));
    prefs.setStringList('favs', favs.toList());
  }

  @override
  Widget build(BuildContext context) {
    final groups = channels.map((c) => c.group).toSet().toList()..sort();
    final list = channels
        .where((c) =>
            (!favOnly || favs.contains(c.url)) &&
            (group == null || c.group == group) &&
            c.name.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('IPTV Player'),
        actions: [
          IconButton(
            tooltip: 'Favoris uniquement',
            icon: Icon(favOnly ? Icons.star : Icons.star_border),
            onPressed: () => setState(() => favOnly = !favOnly),
          ),
          if (playlists.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: 'Mes playlists',
              icon: const Icon(Icons.playlist_play),
              onSelected: (u) => _load(u),
              itemBuilder: (_) => [
                for (final p in playlists)
                  PopupMenuItem(value: p, child: Text(p.length > 50 ? '${p.substring(0, 50)}…' : p)),
              ],
            ),
          IconButton(tooltip: 'Ajouter une playlist', icon: const Icon(Icons.add), onPressed: _addPlaylist),
          IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh),
            onPressed: current == null ? null : () => _load(current!),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Rechercher une chaîne', border: OutlineInputBorder()),
                onChanged: (v) => setState(() => query = v),
              ),
            ),
            const SizedBox(width: 8),
            DropdownButton<String?>(
              value: group,
              hint: const Text('Catégorie'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Toutes')),
                for (final g in groups) DropdownMenuItem(value: g, child: Text(g, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => group = v),
            ),
          ]),
        ),
        if (loading) const LinearProgressIndicator(),
        if (error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
        Expanded(
          child: channels.isEmpty && !loading
              ? const Center(child: Text('Ajoutez une playlist avec le bouton +'))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final c = list[i];
                    return ListTile(
                      leading: SizedBox(
                        width: 48,
                        child: c.logo.isEmpty
                            ? const Icon(Icons.tv)
                            : Image.network(c.logo, errorBuilder: (_, __, ___) => const Icon(Icons.tv)),
                      ),
                      title: Text(c.name),
                      subtitle: Text(c.group),
                      trailing: IconButton(
                        icon: Icon(favs.contains(c.url) ? Icons.star : Icons.star_border, color: Colors.amber),
                        onPressed: () => _toggleFav(c),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => PlayerPage(channels: list, index: i)),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class PlayerPage extends StatefulWidget {
  final List<Channel> channels;
  final int index;
  const PlayerPage({super.key, required this.channels, required this.index});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player player = Player();
  late final VideoController controller = VideoController(player);
  late int i = widget.index;

  @override
  void initState() {
    super.initState();
    _play();
  }

  void _play() => player.open(Media(widget.channels[i].url));

  void _go(int d) {
    setState(() => i = (i + d) % widget.channels.length);
    if (i < 0) i = widget.channels.length - 1;
    _play();
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.channels[i].name),
          actions: [
            IconButton(icon: const Icon(Icons.skip_previous), onPressed: () => _go(-1)),
            IconButton(icon: const Icon(Icons.skip_next), onPressed: () => _go(1)),
          ],
        ),
        backgroundColor: Colors.black,
        body: Center(child: Video(controller: controller)),
      );
}

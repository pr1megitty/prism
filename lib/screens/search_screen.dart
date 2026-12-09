import 'dart:async';

import 'package:flutter/material.dart';

import '../api/jellyfin_api.dart';
import '../widgets/media_widgets.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _c = TextEditingController();
  Timer? _deb;
  List<Item>? _results;
  bool _loading = false;
  String? _error;
  int _seq = 0;

  @override
  void dispose() {
    _deb?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _deb?.cancel();
    setState(() {});
    if (q.trim().isEmpty) {
      _seq++;
      setState(() {
        _results = null;
        _loading = false;
        _error = null;
      });
      return;
    }
    _deb = Timer(const Duration(milliseconds: 300), () => _run(q.trim()));
  }

  Future<void> _run(String q) async {
    final my = ++_seq;
    setState(() => _loading = true);
    try {
      final r = await api.search(q);
      if (!mounted || my != _seq) return;
      setState(() {
        _results = r;
        _error = null;
      });
    } catch (e) {
      if (!mounted || my != _seq) return;
      setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && my == _seq) setState(() => _loading = false);
    }
  }

  Widget _body() {
    if (_error != null) return Center(child: Text(_error!));
    final r = _results;
    if (r == null) {
      return const Center(
        child: Text('Search your movies and shows', style: TextStyle(color: Colors.white38)),
      );
    }
    if (r.isEmpty && !_loading) {
      return const Center(child: Text('No results', style: TextStyle(color: Colors.white38)));
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 170,
        childAspectRatio: 0.55,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: r.length,
      itemBuilder: (_, i) => PosterCard(item: r[i], width: 170),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: TextField(
              controller: _c,
              onChanged: _onChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search movies and shows',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _loading
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : (_c.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _c.clear();
                              _onChanged('');
                            })),
              ),
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }
}

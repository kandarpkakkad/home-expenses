import 'package:flutter/material.dart';

import 'api.dart';

/// Loads data, shows a spinner / error, and reloads after any write or pull-to-refresh.
class Live<T> extends StatefulWidget {
  const Live({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;
  @override
  State<Live<T>> createState() => _LiveState<T>();
}

class _LiveState<T> extends State<Live<T>> {
  T? _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    api.changes.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(covariant Live<T> old) {
    super.didUpdateWidget(old);
    if (old.load != widget.load) _reload();
  }

  @override
  void dispose() {
    api.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = _data == null);
    try {
      final d = await widget.load();
      if (mounted) setState(() { _data = d; _error = null; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_data == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$_error', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: _reload, child: const Text('Try again')),
        ]),
      );
    }
    return RefreshIndicator(onRefresh: _reload, child: widget.builder(context, _data as T));
  }
}

/// A centred, width-limited scrolling page (keeps the website readable on wide screens).
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = 900});
  final List<Widget> children;
  final double maxWidth;
  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      ],
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
          ?trailing,
        ]),
      );
}

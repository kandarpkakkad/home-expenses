import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api.dart';
import '../live.dart';
import '../theme.dart';

/// Everything anyone changed, newest first. Opening it marks everything as read.
class ActivityScreen extends StatelessWidget {
  const ActivityScreen({super.key, required this.onRead});
  final VoidCallback onRead;

  static const _icons = {'added': Icons.add_circle_outline, 'updated': Icons.edit_outlined, 'deleted': Icons.delete_outline, 'reminder': Icons.alarm};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Activity')),
      body: Live<Json>(
        load: () async {
          final d = await api.get('/api/activity?limit=100') as Json;
          final items = (d['items'] as List).cast<Json>();
          if (items.isNotEmpty) {
            await api.postQuiet('/api/activity/read', {'lastId': items.first['id']});
            onRead();
          }
          return d;
        },
        builder: (context, d) {
          final items = (d['items'] as List).cast<Json>();
          final lastRead = d['lastReadId'] as int? ?? 0;
          return PageBody(maxWidth: 700, children: [
            if (items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No activity yet'))),
            for (final a in items)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                color: (a['id'] as int) > lastRead && a['actor'] != api.userName ? context.colour('unread') : null,
                child: ListTile(
                  leading: Icon(_icons[a['action']] ?? Icons.notifications_none),
                  title: Text(a['summary'] as String),
                  subtitle: Text(_when(a['created_at'] as String)),
                ),
              ),
          ]);
        },
      ),
    );
  }

  static String _when(String utc) {
    final t = DateTime.parse('${utc.replaceFirst(' ', 'T')}Z').toLocal();
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24 && t.day == now.day) return 'today ${DateFormat.jm().format(t)}';
    return DateFormat('d MMM, h:mm a').format(t);
  }
}

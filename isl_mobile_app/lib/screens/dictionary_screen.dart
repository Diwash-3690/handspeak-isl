import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class IslDictionaryScreen extends StatefulWidget {
  const IslDictionaryScreen({super.key});

  @override
  State<IslDictionaryScreen> createState() => _IslDictionaryScreenState();
}

class _IslDictionaryScreenState extends State<IslDictionaryScreen> {
  List<Map<String, dynamic>> _allSigns = [];
  String _query = '';
  String _selectedCategory = 'All';

  @override
  void initState() {
    super.initState();
    _loadDictionary();
  }

  Future<void> _loadDictionary() async {
    final raw = await rootBundle.loadString('assets/data/isl_dictionary.json');
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final list = (decoded['signs'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    if (mounted) {
      setState(() => _allSigns = list);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = ['All', 'Alphabet', 'Greeting', 'Emergency', 'Daily Need', 'Response'];
    final filtered = _allSigns.where((item) {
      final matchesCat = _selectedCategory == 'All' || item['category'] == _selectedCategory;
      final q = _query.trim().toLowerCase();
      final matchesQuery = q.isEmpty ||
          (item['code'] as String).toLowerCase().contains(q) ||
          (item['description'] as String).toLowerCase().contains(q);
      return matchesCat && matchesQuery;
    }).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Official ISL Reference')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search ISL sign (e.g. A, NAMASTE, HELP)...',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final cat = categories[idx];
                return ChoiceChip(
                  label: Text(cat),
                  selected: _selectedCategory == cat,
                  onSelected: (_) => setState(() => _selectedCategory = cat),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (context, idx) {
                final sign = filtered[idx];
                final hands = sign['hands'] as int;
                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: hands == 2 ? Colors.teal : Colors.blueGrey,
                      child: Text(
                        '${hands}H',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                    title: Text(
                      '${sign['code']}  •  ${sign['category']}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(sign['description'] as String),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

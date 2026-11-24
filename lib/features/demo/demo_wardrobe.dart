import 'dart:convert';

/// Un capo di un armadio di prova: nome, pezzi e scheda dell'AI (la stringa
/// che va in `items.ai_metadata`).
typedef DemoItem = ({String name, int quantity, String aiMetadata});

/// I due armadi di prova della build del test chiuso, presi dal banco
/// (`wardrobe_mediterraneo` e `wardrobe_femminile`) con i nomi in inglese.
/// Ognuno diventa una casa con quel nome.
const kDemoWardrobes = [
  (name: "Marco's home (for men)", asset: 'assets/demo/armadio_marco.json'),
  (name: "Giulia's home (for women)", asset: 'assets/demo/armadio_giulia.json'),
];

/// Le voci `{name, quantity, ai_metadata}` di un asset di armadio. Le voci
/// senza nome o senza scheda si scartano; la quantità è almeno 1.
List<DemoItem> parseDemoWardrobe(String json) {
  final decoded = jsonDecode(json);
  if (decoded is! List) return const [];
  return [
    for (final entry in decoded)
      if (entry is Map &&
          entry['name'] is String &&
          entry['ai_metadata'] is String)
        (
          name: entry['name'] as String,
          quantity: switch (entry['quantity']) {
            final int q when q >= 1 => q,
            _ => 1,
          },
          aiMetadata: entry['ai_metadata'] as String,
        ),
  ];
}

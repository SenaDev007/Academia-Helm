import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════
// Catalogue des THÈMES du site institutionnel — miroir EXACT de
// `lib/themes/themes.config.ts` (web) : 40 designs professionnels.
// Généré par scripts/gen_cms_themes.py — couleurs primary/background en
// mode light pour les vignettes de prévisualisation.
// ═══════════════════════════════════════════════════════════════════════

class CmsTheme {
  final String id;
  final String name;
  final String description;
  final Color primaryColor;
  final Color backgroundColor;

  const CmsTheme({
    required this.id,
    required this.name,
    required this.description,
    required this.primaryColor,
    required this.backgroundColor,
  });
}

const List<CmsTheme> kCmsThemes = <CmsTheme>[
  CmsTheme(
    id: 'amber-minimal',
    name: 'Helm Amber Minimal',
    description: 'Minimaliste ambré — épuré, accent chaleureux',
    primaryColor: Color(0xFFF59F0A),
    backgroundColor: Color(0xFFE6E6E6),
  ),
  CmsTheme(
    id: 'amethyst-haze',
    name: 'Helm Amethyst Haze',
    description: 'Violet brumeux — doux et mystérieux',
    primaryColor: Color(0xFFAA97C9),
    backgroundColor: Color(0xFFDFDCEF),
  ),
  CmsTheme(
    id: 'bold-tech',
    name: 'Helm Bold Tech',
    description: 'Tech moderne — bleu électrique vif',
    primaryColor: Color(0xFF895AF6),
    backgroundColor: Color(0xFFE0E8FF),
  ),
  CmsTheme(
    id: 'bubblegum',
    name: 'Helm Bubblegum',
    description: 'Rose bonbon — ludique et joyeux',
    primaryColor: Color(0xFFFBE2A7),
    backgroundColor: Color(0xFFF3E2EA),
  ),
  CmsTheme(
    id: 'caffeine',
    name: 'Helm Caffeine',
    description: 'Chaleureux — crème et accents oranges',
    primaryColor: Color(0xFFFFE0C2),
    backgroundColor: Color(0xFFEDEDED),
  ),
  CmsTheme(
    id: 'candyland',
    name: 'Helm Candyland',
    description: 'Rose pastel — féerique et doux',
    primaryColor: Color(0xFFFF99CC),
    backgroundColor: Color(0xFFE6E6E6),
  ),
  CmsTheme(
    id: 'catppuccin',
    name: 'Helm Catppuccin',
    description: 'Palette pastel culte — douceur et repos',
    primaryColor: Color(0xFFCAA6F7),
    backgroundColor: Color(0xFFCDD6F4),
  ),
  CmsTheme(
    id: 'claude',
    name: 'Helm Claude',
    description: 'Beige chaleureux — sobriété élégante',
    primaryColor: Color(0xFFD97959),
    backgroundColor: Color(0xFFC3C0B6),
  ),
  CmsTheme(
    id: 'claymorphism',
    name: 'Helm Claymorphism',
    description: 'Argile 3D — formes douces et tactiles',
    primaryColor: Color(0xFF828DF8),
    backgroundColor: Color(0xFFE1E7EF),
  ),
  CmsTheme(
    id: 'clean-slate',
    name: 'Helm Clean Slate',
    description: 'Bleu minimaliste — pro et épuré',
    primaryColor: Color(0xFF828DF8),
    backgroundColor: Color(0xFFE1E7EF),
  ),
  CmsTheme(
    id: 'cosmic-night',
    name: 'Helm Cosmic Night',
    description: 'Bleu nuit cosmique — profondeur stellaire',
    primaryColor: Color(0xFFA38FFF),
    backgroundColor: Color(0xFFE1E1F5),
  ),
  CmsTheme(
    id: 'default',
    name: 'Helm Default',
    description: 'shadcn par défaut — neutre universel',
    primaryColor: Color(0xFFFAFAFA),
    backgroundColor: Color(0xFFFAFAFA),
  ),
  CmsTheme(
    id: 'doom-64',
    name: 'Helm Doom 64',
    description: 'Rétro sombre néon — ambiance arcade',
    primaryColor: Color(0xFFE53734),
    backgroundColor: Color(0xFFE0E0E0),
  ),
  CmsTheme(
    id: 'elegant-luxury',
    name: 'Helm Elegant Luxury',
    description: 'Or sur noir — luxe et prestige',
    primaryColor: Color(0xFFBA1C1C),
    backgroundColor: Color(0xFFF5F5F4),
  ),
  CmsTheme(
    id: 'graphite',
    name: 'Helm Graphite',
    description: 'Gris minimaliste — élégance discrète',
    primaryColor: Color(0xFFA1A1A1),
    backgroundColor: Color(0xFFD9D9D9),
  ),
  CmsTheme(
    id: 'kodama-grove',
    name: 'Helm Kodama Grove',
    description: 'Vert forêt japonais — sérinité naturelle',
    primaryColor: Color(0xFF899F7A),
    backgroundColor: Color(0xFFEDE4D4),
  ),
  CmsTheme(
    id: 'midnight-bloom',
    name: 'Helm Midnight Bloom',
    description: 'Bleu nuit floral — mystérieux et raffiné',
    primaryColor: Color(0xFF6B5BE6),
    backgroundColor: Color(0xFFE6E6E6),
  ),
  CmsTheme(
    id: 'mocha-mousse',
    name: 'Helm Mocha Mousse',
    description: 'Marron café — chaleureux et réconfortant',
    primaryColor: Color(0xFFC39E88),
    backgroundColor: Color(0xFFF1F0E4),
  ),
  CmsTheme(
    id: 'modern-minimal',
    name: 'Helm Modern Minimal',
    description: 'Noir épuré — minimalisme absolu',
    primaryColor: Color(0xFF3C83F6),
    backgroundColor: Color(0xFFE6E6E6),
  ),
  CmsTheme(
    id: 'mono',
    name: 'Helm Mono',
    description: 'Monochrome — pureté du noir et blanc',
    primaryColor: Color(0xFF737373),
    backgroundColor: Color(0xFFFAFAFA),
  ),
  CmsTheme(
    id: 'nature',
    name: 'Helm Nature',
    description: 'Vert nature — fraîcheur et vitalité',
    primaryColor: Color(0xFF4CAE4F),
    backgroundColor: Color(0xFFF0EBE5),
  ),
  CmsTheme(
    id: 'neo-brutalism',
    name: 'Helm Neo Brutalism',
    description: 'Brutalisme — couleurs vives et contrastes',
    primaryColor: Color(0xFFFF6666),
    backgroundColor: Color(0xFFFFFFFF),
  ),
  CmsTheme(
    id: 'northern-lights',
    name: 'Helm Northern Lights',
    description: 'Aurores boréales — magie polaire',
    primaryColor: Color(0xFF33CC33),
    backgroundColor: Color(0xFFE6E6E6),
  ),
  CmsTheme(
    id: 'notebook',
    name: 'Helm Notebook',
    description: 'Cahier annoté — ambiance scolaire',
    primaryColor: Color(0xFFB0B0B0),
    backgroundColor: Color(0xFFDBDBDB),
  ),
  CmsTheme(
    id: 'ocean-breeze',
    name: 'Helm Ocean Breeze',
    description: 'Bleu océan — fraîcheur marine',
    primaryColor: Color(0xFF36D399),
    backgroundColor: Color(0xFFD1D5DB),
  ),
  CmsTheme(
    id: 'origin-ui',
    name: 'Helm Origin UI',
    description: 'Origin Labs — design tech moderne',
    primaryColor: Color(0xFFFAFAFA),
    backgroundColor: Color(0xFFFAFAFA),
  ),
  CmsTheme(
    id: 'pastel-dreams',
    name: 'Helm Pastel Dreams',
    description: 'Rêves pastel — douceur onirique',
    primaryColor: Color(0xFFC0AAFD),
    backgroundColor: Color(0xFFE0E8FF),
  ),
  CmsTheme(
    id: 'perpetuity',
    name: 'Helm Perpetuity',
    description: 'Bleu perpétuel — sobriété intemporelle',
    primaryColor: Color(0xFF4FE8E8),
    backgroundColor: Color(0xFF4FE8E8),
  ),
  CmsTheme(
    id: 'quantum-rose',
    name: 'Helm Quantum Rose',
    description: 'Rose quantum néon — futuriste',
    primaryColor: Color(0xFFFF6BF0),
    backgroundColor: Color(0xFFFFB2FF),
  ),
  CmsTheme(
    id: 'retro-arcade',
    name: 'Helm Retro Arcade',
    description: 'Cyan rétro — ambiance années 80',
    primaryColor: Color(0xFFD33682),
    backgroundColor: Color(0xFF92A0A0),
  ),
  CmsTheme(
    id: 'soft-pop',
    name: 'Helm Soft Pop',
    description: 'Pop art doux — moderne et accueillant',
    primaryColor: Color(0xFF828DF8),
    backgroundColor: Color(0xFFFFFFFF),
  ),
  CmsTheme(
    id: 'solar-dusk',
    name: 'Helm Solar Dusk',
    description: 'Coucher de soleil — chaleur dorée',
    primaryColor: Color(0xFFF97415),
    backgroundColor: Color(0xFFF5F5F4),
  ),
  CmsTheme(
    id: 'starry-night',
    name: 'Helm Starry Night',
    description: 'Nuit étoilée — poésie céleste',
    primaryColor: Color(0xFF3A5BA1),
    backgroundColor: Color(0xFFE7EBF3),
  ),
  CmsTheme(
    id: 'sunset-horizon',
    name: 'Helm Sunset Horizon',
    description: 'Horizon couchant — dégradés chaleureux',
    primaryColor: Color(0xFFFF8161),
    backgroundColor: Color(0xFFF2E8E3),
  ),
  CmsTheme(
    id: 'supabase',
    name: 'Helm Supabase',
    description: 'Vert Supabase — tech et moderne',
    primaryColor: Color(0xFF006139),
    backgroundColor: Color(0xFFE1E7EF),
  ),
  CmsTheme(
    id: 't3-chat',
    name: 'Helm T3 Chat',
    description: 'Violet T3 — interface chat moderne',
    primaryColor: Color(0xFFA3004C),
    backgroundColor: Color(0xFFD2C4DE),
  ),
  CmsTheme(
    id: 'tangerine',
    name: 'Helm Tangerine',
    description: 'Orange mandarine — énergie et vitalité',
    primaryColor: Color(0xFFE05D38),
    backgroundColor: Color(0xFFE6E6E6),
  ),
  CmsTheme(
    id: 'twitter',
    name: 'Helm Twitter',
    description: 'Noir Twitter/X — minimalisme social',
    primaryColor: Color(0xFF1E9CF1),
    backgroundColor: Color(0xFFE6E9EA),
  ),
  CmsTheme(
    id: 'vintage-paper',
    name: 'Helm Vintage Paper',
    description: 'Papier vintage — nostalgie littéraire',
    primaryColor: Color(0xFFC1A181),
    backgroundColor: Color(0xFFECE6D9),
  ),
  CmsTheme(
    id: 'violet-bloom',
    name: 'Helm Violet Bloom',
    description: 'Violet floral — élégance botanique',
    primaryColor: Color(0xFF8D5CFF),
    backgroundColor: Color(0xFFF0F0F0),
  ),
];

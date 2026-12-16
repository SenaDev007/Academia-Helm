import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/notifications/notification_repository.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 1 « Tableau de bord » — miroir du web /app/parent (ParentDashboard
// + ChildDetail) : cartes enfants, suivi du jour, situation financière,
// derniers bulletins, devoirs en cours, notifications récentes.
// ═══════════════════════════════════════════════════════════════════════════

class ParentDashboardScreen extends ConsumerStatefulWidget {
  const ParentDashboardScreen({super.key, this.onOpenChildren});

  final VoidCallback? onOpenChildren;

  @override
  ConsumerState<ParentDashboardScreen> createState() =>
      _ParentDashboardScreenState();
}

class _ParentDashboardScreenState extends ConsumerState<ParentDashboardScreen> {
  bool _loadingFinance = true;
  String? _financeError;
  Map<String, dynamic> _payments = const <String, dynamic>{};

  bool _loadingToday = true;
  String? _todayError;
  Map<String, dynamic> _today = const <String, dynamic>{};

  bool _loadingResults = true;
  String? _resultsError;
  List<Map<String, dynamic>> _results = const <Map<String, dynamic>>[];

  bool _loadingNotifs = true;
  List<NotificationItem> _notifs = const <NotificationItem>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _loadAll() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) {
      if (!mounted) return;
      setState(() {
        _loadingFinance = false;
        _loadingToday = false;
        _loadingResults = false;
        _loadingNotifs = false;
      });
      return;
    }
    final String studentId = (children[idx]['id'] ?? '').toString();
    final ParentRepository repo =
        ParentRepository(ref.read(apiClientProvider).dio);

    setState(() {
      _loadingFinance = _payments.isEmpty;
      _loadingToday = _today.isEmpty;
      _loadingResults = _results.isEmpty;
      _loadingNotifs = _notifs.isEmpty;
      _financeError = null;
      _todayError = null;
      _resultsError = null;
    });

    // 4 chargements indépendants en parallèle — chaque section garde son
    // propre état loading / erreur (comme les hooks React Query du web).
    await Future.wait<void>(<Future<void>>[
      _loadPayments(repo, studentId, yearId),
      _loadToday(repo, studentId, yearId),
      _loadResults(repo, studentId, yearId),
      _loadNotifications(),
    ]);
  }

  Future<void> _loadPayments(
      ParentRepository repo, String studentId, String yearId) async {
    try {
      // ⭐ 2026-12-14 — VÉRITÉ FINANCIÈRE (parité module Paiement + web) :
      //    le dashboard lit le BREAKDOWN `/parent/finance/:id/breakdown`
      //    (réductions fee_overrides + arriérés RÉELS fee_arrears) au lieu
      //    des agrégats bruts student_accounts de /parent/payments.
      Map<String, dynamic> p;
      try {
        p = await repo.financeBreakdown(studentId, yearId);
        if (!p.containsKey('totalDue') && p['totals'] is Map<String, dynamic>) {
          // Normalisation : aplatit totals.* à la racine pour _financeCard.
          final Map<String, dynamic> totals =
              p['totals'] as Map<String, dynamic>;
          p = <String, dynamic>{
            ...p,
            'totalDue': totals['totalDue'],
            'totalPaid': totals['totalPaid'],
            'totalRemaining': totals['balance'],
            'balance': totals['balance'],
          };
        }
      } catch (_) {
        // Repli : l'ancien endpoint reste la roue de secours hors ligne.
        p = await repo.payments(studentId, yearId);
      }
      if (!mounted) return;
      setState(() {
        _payments = p;
        _loadingFinance = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _financeError = e.message;
        _loadingFinance = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _financeError = 'Erreur de chargement';
        _loadingFinance = false;
      });
    }
  }

  Future<void> _loadToday(
      ParentRepository repo, String studentId, String yearId) async {
    try {
      final Map<String, dynamic> t = await repo.today(studentId, yearId);
      if (!mounted) return;
      setState(() {
        _today = t;
        _loadingToday = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _todayError = e.message;
        _loadingToday = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _todayError = 'Erreur de chargement';
        _loadingToday = false;
      });
    }
  }

  Future<void> _loadResults(
      ParentRepository repo, String studentId, String yearId) async {
    try {
      final List<Map<String, dynamic>> r =
          await repo.results(studentId, yearId);
      if (!mounted) return;
      setState(() {
        _results = r;
        _loadingResults = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _resultsError = e.message;
        _loadingResults = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resultsError = 'Erreur de chargement';
        _loadingResults = false;
      });
    }
  }

  Future<void> _loadNotifications() async {
    try {
      final List<NotificationItem> n =
          await ref.read(notificationRepositoryProvider).list(limit: 5);
      if (!mounted) return;
      setState(() {
        _notifs = n;
        _loadingNotifs = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingNotifs = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final String yearLabel = ref.watch(parentAcademicYearLabelProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    // Rechargement des sections quand l'enfant sélectionné change (le web
    // refetch chaque hook selon selectedChild — même comportement ici).
    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _loadAll();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};

    if (children.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const SizedBox(height: 32),
          const ParentEmptyState(
            icon: Icons.groups,
            title: 'Aucun enfant lié à votre compte',
            message:
                "Contactez l'administration de l'école pour lier vos enfants à votre compte.",
          ),
        ],
      );
    }

    final Map<String, dynamic> account =
        child['account'] is Map<String, dynamic>
            ? child['account'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final num balance = _num(account['balance']);

    return SafeArea(
      child: RefreshIndicator(
        color: HelmPalette.navySite,
        onRefresh: _loadAll,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: <Widget>[
            // ── En-tête ──
            FadeSlideIn(
              delay: Duration.zero,
              child: Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                    ),
                    child: const Icon(Icons.dashboard_outlined,
                        size: 20, color: HelmPalette.navySite),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Tableau de bord',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        Text(
                          '${children.length} enfant(s) · $yearLabel',
                          style: TextStyle(
                            fontSize: 12,
                            color:
                                HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── KPIs ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 40),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints c) {
                  final int cols = c.maxWidth >= 600 ? 4 : 2;
                  return _kpiGrid(cols, balance);
                },
              ),
            ),
            const SizedBox(height: 18),

            // ── Vos enfants ──
            _sectionHeader('Vos enfants', Icons.groups,
                subtitle: 'Touchez une carte pour ouvrir le suivi détaillé'),
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints c) {
                  final bool twoCols = c.maxWidth >= 600;
                  if (twoCols) {
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: <Widget>[
                        for (int i = 0; i < children.length; i++)
                          SizedBox(
                            width: (c.maxWidth - 12) / 2,
                            child: _childCard(children[i], i, idx),
                          ),
                      ],
                    );
                  }
                  return Column(
                    children: <Widget>[
                      for (int i = 0; i < children.length; i++) ...<Widget>[
                        _childCard(children[i], i, idx),
                        if (i < children.length - 1) const SizedBox(height: 12),
                      ],
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 18),

            // ── Suivi du jour ──
            _sectionHeader('Suivi du jour', Icons.calendar_today_outlined),
            FadeSlideIn(
              delay: const Duration(milliseconds: 120),
              child: _todayCard(child),
            ),
            const SizedBox(height: 18),

            // ── Situation financière ──
            _sectionHeader(
              'Situation financière',
              Icons.wallet_outlined,
              subtitle:
                  '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}',
            ),
            FadeSlideIn(
              delay: const Duration(milliseconds: 160),
              child: _financeCard(),
            ),
            const SizedBox(height: 18),

            // ── Derniers bulletins ──
            _sectionHeader('Derniers bulletins', Icons.description_outlined),
            FadeSlideIn(
              delay: const Duration(milliseconds: 200),
              child: _resultsCard(),
            ),
            const SizedBox(height: 18),

            // ── Notifications récentes ──
            _sectionHeader('Notifications récentes',
                Icons.notifications_outlined),
            FadeSlideIn(
              delay: const Duration(milliseconds: 240),
              child: _notificationsCard(),
            ),
          ],
        ),
      ),
    );
  }

  // ── Widgets ──

  Widget _kpiGrid(int cols, num balance) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final Map<String, dynamic> todayAttendance =
        _today['attendance'] is Map<String, dynamic>
            ? _today['attendance'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final List<dynamic> todayHw =
        _today['homeworks'] is List ? _today['homeworks'] as List<dynamic> : const <dynamic>[];

    final List<_Kpi> kpis = <_Kpi>[
      _Kpi('Enfants', '${children.length}', Icons.groups,
          HelmPalette.navySite),
      _Kpi(
        'Présence du jour',
        todayAttendance.isEmpty
            ? '—'
            : attendanceLabel(todayAttendance['status']?.toString()),
        Icons.event_available,
        attendanceColor(todayAttendance['status']?.toString()),
      ),
      _Kpi('Devoirs du jour', '${todayHw.length}', Icons.menu_book,
          HelmPalette.emeraldDeep),
      _Kpi(
        'Reste à payer',
        fmtAmount(balance),
        Icons.payments_outlined,
        balance <= 0 ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
      ),
    ];
    return GridView.count(
      crossAxisCount: cols,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: cols >= 4 ? 1.35 : 1.55,
      children: kpis
          .map((_Kpi k) => HelmCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(k.icon, size: 17, color: k.color),
                    const SizedBox(height: 6),
                    Text(
                      k.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: k.color,
                      ),
                    ),
                    Text(
                      k.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ))
          .toList(),
    );
  }

  Widget _sectionHeader(String title, IconData icon, {String? subtitle}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 16,
            decoration: BoxDecoration(
              color: HelmPalette.emerald,
              borderRadius: BorderRadius.circular(HelmRadius.pill),
            ),
          ),
          const SizedBox(width: 8),
          Icon(icon, size: 15, color: HelmPalette.graphite500),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: HelmPalette.graphite700,
              ),
            ),
          ),
          if (subtitle != null && subtitle.trim().isNotEmpty)
            Flexible(
              child: Text(
                subtitle.trim(),
                style: TextStyle(
                  fontSize: 11,
                  color: HelmPalette.graphite500.withValues(alpha: 0.9),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
              ),
            ),
        ],
      ),
    );
  }

  Widget _childCard(Map<String, dynamic> child, int index, int selectedIdx) {
    final Map<String, dynamic> account =
        child['account'] is Map<String, dynamic>
            ? child['account'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final num balance = _num(account['balance']);
    final bool isPaid = balance <= 0;
    final Map<String, dynamic> teacher =
        child['teacher'] is Map<String, dynamic>
            ? child['teacher'] as Map<String, dynamic>
            : const <String, dynamic>{};
    // ⭐ 2026-12-14 — écoles bilingues : titulaire de la piste anglophone.
    final Map<String, dynamic> teacherEn =
        child['teacherEn'] is Map<String, dynamic>
            ? child['teacherEn'] as Map<String, dynamic>
            : const <String, dynamic>{};

    return FadeSlideIn(
      delay: Duration(milliseconds: index * 40),
      child: HelmCard(
        onTap: () {
          ref.read(selectedChildIndexProvider.notifier).state = index;
          widget.onOpenChildren?.call();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                _childAvatar(child),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        '${(child['className'] ?? 'Classe non assignée').toString()} · ${(child['matricule'] ?? '—').toString()}',
                        style: TextStyle(
                          fontSize: 11,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (index == selectedIdx)
                  Icon(Icons.check_circle,
                      size: 16, color: HelmPalette.emeraldDeep),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: isPaid
                    ? HelmPalette.emeraldDeep.withValues(alpha: 0.10)
                    : HelmPalette.crimson600.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(HelmRadius.chip),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    isPaid ? Icons.check_circle : Icons.wallet_outlined,
                    size: 14,
                    color: isPaid
                        ? HelmPalette.emeraldDeep
                        : HelmPalette.crimson600,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isPaid
                          ? 'Scolarité à jour'
                          : 'Reste à payer : ${fmtMoney(balance)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isPaid
                            ? HelmPalette.emeraldDeep
                            : HelmPalette.crimson600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (teacher['name'] != null) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Icon(Icons.school_outlined,
                      size: 13, color: HelmPalette.graphite500),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Titulaire : ${(teacher['name'] ?? '').toString()}',
                      style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            // ⭐ 2026-12-14 — écoles bilingues : enseignant titulaire de la
            //    piste anglophone affiché sous le titulaire FR.
            if (teacherEn['name'] != null) ...<Widget>[
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Icon(Icons.school_outlined,
                      size: 13, color: HelmPalette.navySite),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Titulaire (piste anglophone) : '
                      '${(teacherEn['name'] ?? '').toString()}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navySite.withValues(alpha: 0.95),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Text(
                  'Voir le détail',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navySite,
                  ),
                ),
                const Icon(Icons.chevron_right,
                    size: 14, color: HelmPalette.navySite),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _childAvatar(Map<String, dynamic> child) {
    final String photoUrl = (child['photoUrl'] ?? '').toString();
    if (photoUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        child: Image.network(
          photoUrl,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _avatarFallback(child),
        ),
      );
    }
    return _avatarFallback(child);
  }

  Widget _avatarFallback(Map<String, dynamic> child) {
    final String fn = (child['firstName'] ?? '').toString();
    final String ln = (child['lastName'] ?? '').toString();
    final String initials = ((fn.isNotEmpty ? fn[0] : '') + (ln.isNotEmpty ? ln[0] : ''))
        .toUpperCase();
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: HelmPalette.brandGradient,
      ),
      child: Text(
        initials.isEmpty ? '—' : initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _todayCard(Map<String, dynamic> child) {
    if (_loadingToday) {
      return HelmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const ShimmerBox(width: 140, height: 12),
            const SizedBox(height: 10),
            const ShimmerBox(width: double.infinity, height: 40, radius: HelmRadius.field),
          ],
        ),
      );
    }
    if (_todayError != null) {
      return ErrorPanel(message: _todayError!, onRetry: _loadAll);
    }
    final Map<String, dynamic> attendance =
        _today['attendance'] is Map<String, dynamic>
            ? _today['attendance'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> cahier =
        _today['cahierJournal'] is Map<String, dynamic>
            ? _today['cahierJournal'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> todayEntries =
        cahier['todayEntries'] is Map<String, dynamic>
            ? cahier['todayEntries'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final List<dynamic> homeworks =
        _today['homeworks'] is List ? _today['homeworks'] as List<dynamic> : const <dynamic>[];

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final int cols = c.maxWidth >= 600 ? 3 : 2;
              final double w = (c.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: <Widget>[
                  _todayTile(
                    width: w,
                    icon: Icons.how_to_reg,
                    label: 'Présence',
                    child: attendance.isEmpty
                        ? const Text('Non relevée',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: HelmPalette.graphite500))
                        : statusBadge(
                            attendanceLabel(attendance['status']?.toString()),
                            attendanceColor(attendance['status']?.toString()),
                          ),
                  ),
                  _todayTile(
                    width: w,
                    icon: Icons.auto_stories,
                    label: 'Cours du jour',
                    child: Text(
                      cahier.isEmpty
                          ? 'Cahier non disponible'
                          : '${todayEntries.length} matière(s) programmée(s)',
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite700),
                    ),
                  ),
                  _todayTile(
                    width: w,
                    icon: Icons.menu_book,
                    label: 'Devoirs à faire',
                    child: Text(
                      '${homeworks.length} devoir(s)',
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navySite),
                    ),
                  ),
                ],
              );
            },
          ),
          if (homeworks.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            const Text(
              'Devoirs en cours',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: HelmPalette.graphite500,
              ),
            ),
            const SizedBox(height: 8),
            ...homeworks.take(4).map((dynamic hw) {
              final Map<String, dynamic> h =
                  hw is Map<String, dynamic> ? hw : const <String, dynamic>{};
              final Map<String, dynamic> st =
                  h['taskStatus'] is Map<String, dynamic>
                      ? h['taskStatus'] as Map<String, dynamic>
                      : const <String, dynamic>{};
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Icon(Icons.arrow_right,
                        size: 15, color: HelmPalette.emeraldDeep),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            (h['title'] ?? 'Devoir').toString(),
                            style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navy900),
                          ),
                          Text(
                            '${(h['subjectName'] ?? '').toString()} · À rendre : ${fmtDate(h['dueDate']?.toString())}',
                            style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    statusBadge(
                      taskStatusLabel(st['status']?.toString()),
                      taskStatusColor(st['status']?.toString()),
                      fontSize: 10,
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _todayTile({
    required double width,
    required IconData icon,
    required String label,
    required Widget child,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(HelmRadius.field),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 13, color: HelmPalette.emeraldDeep),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label.toUpperCase(),
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }

  Widget _financeCard() {
    if (_loadingFinance) {
      return HelmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const ShimmerBox(width: 180, height: 12),
            const SizedBox(height: 10),
            const ShimmerBox(width: double.infinity, height: 56, radius: HelmRadius.field),
          ],
        ),
      );
    }
    if (_financeError != null) {
      return ErrorPanel(message: _financeError!, onRetry: _loadAll);
    }
    final num totalDue = _num(_payments['totalDue']);
    final num totalPaid = _num(_payments['totalPaid']);
    final num remaining = _num(_payments['totalRemaining'] ?? _payments['balance']);
    // ⭐ 2026-12-14 — arriérés RÉELS (breakdown : Σ fee_arrears ouverts) et
    //    réductions appliquées (Σ fee_overrides) — vérité du module Paiement.
    final num arrears = _num(_payments['actualArrears'] ?? _payments['arrears']);
    // ⭐ 2026-12-16 — FIX « les réductions ne sont pas conformes au web » :
    //    l'API breakdown N'EXPOSE PAS `reductionTotal` à la racine — le web
    //    calcule Σ breakdowns[hasOverride].reductionAmount (parent/page.tsx:193).
    //    Le mobile lisait une clé inexistante → badge jamais affiché.
    final List<Map<String, dynamic>> reductions = _reductionItems(_payments);
    final num reductionTotal = reductions.fold<num>(
        0, (num s, Map<String, dynamic> b) => s + (_num(b['reductionAmount'])));
    final String status = (_payments['status'] ?? 'N/A').toString();

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Reste à payer : ${fmtMoney(remaining)}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: remaining <= 0
                        ? HelmPalette.emeraldDeep
                        : HelmPalette.crimson600,
                  ),
                ),
              ),
              statusBadge(
                remaining <= 0 ? 'À jour' : status,
                remaining <= 0 ? HelmPalette.emeraldDeep : HelmPalette.amber,
              ),
            ],
          ),
          if (reductionTotal > 0) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: HelmPalette.amber.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(HelmRadius.field),
                border: Border.all(
                    color: HelmPalette.amber.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.trending_down_outlined,
                      size: 16, color: HelmPalette.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      // ⭐ parité web : « Réduction(s) appliquée(s) » pluriel
                      //    selon le nombre de frais personnalisés.
                      'Réduction${reductions.length > 1 ? 's' : ''} '
                          'appliquée${reductions.length > 1 ? 's' : ''}',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.amber),
                    ),
                  ),
                  Text(
                    '−${fmtMoney(reductionTotal)}',
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.amber),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final int cols = c.maxWidth >= 600 ? 4 : 2;
              final double w = (c.maxWidth - (cols - 1) * 10) / cols;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  _moneyTile(w, 'Total dû', fmtAmount(totalDue),
                      HelmPalette.navy900, HelmPalette.mist),
                  _moneyTile(w, 'Payé', fmtAmount(totalPaid),
                      HelmPalette.emeraldDeep,
                      HelmPalette.emeraldDeep.withValues(alpha: 0.08)),
                  _moneyTile(w, 'Restant', fmtAmount(remaining),
                      HelmPalette.crimson600,
                      HelmPalette.crimson600.withValues(alpha: 0.06)),
                  _moneyTile(w, 'Arriérés', fmtAmount(arrears),
                      HelmPalette.amber, HelmPalette.amber.withValues(alpha: 0.08)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _moneyTile(double w, String label, String value, Color color, Color bg) {
    return Container(
      width: w,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(HelmRadius.field),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.95))),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }

  Widget _resultsCard() {
    if (_loadingResults) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: double.infinity, height: 14),
            const SizedBox(height: 8),
            const ShimmerBox(width: double.infinity, height: 14),
          ],
        ),
      );
    }
    if (_resultsError != null) {
      return ErrorPanel(message: _resultsError!, onRetry: _loadAll);
    }
    if (_results.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.description_outlined,
        title: 'Aucun bulletin disponible',
        message:
            "Les bulletins seront publiés par l'école après les compositions.",
      );
    }
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (int i = 0; i < _results.take(3).length; i++) ...<Widget>[
            _resultRow(_results[i]),
            if (i < _results.take(3).length - 1) const Divider(height: 18),
          ],
          if (_results.length > 3)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Dans « Notes et Bulletins » : ${_results.length} bulletin(s) au total.',
                style: TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500.withValues(alpha: 0.9),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _resultRow(Map<String, dynamic> rc) {
    final num? avg = _numOrNull(rc['overallAverage']);
    final String quarter = (rc['quarterName'] ?? 'Bulletin').toString();
    final String evalType = (rc['evaluationTypeName'] ?? '').toString();
    return Row(
      children: <Widget>[
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: HelmPalette.navySite.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(HelmRadius.chip),
          ),
          child: const Icon(Icons.description_outlined,
              size: 17, color: HelmPalette.navySite),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                evalType.isEmpty ? quarter : '$quarter — $evalType',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.navy900,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                'Publié le ${fmtDateLong(rc['publishedAt']?.toString() ?? rc['createdAt']?.toString())}',
                style: TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.95),
                ),
              ),
            ],
          ),
        ),
        if (avg != null)
          statusBadge('Moy. ${avg.toStringAsFixed(2)}/20',
              HelmPalette.emeraldDeep, fontSize: 10.5),
        if (rc['rank'] != null) ...<Widget>[
          const SizedBox(width: 6),
          statusBadge('Rang ${rc['rank']}', HelmPalette.navySite, fontSize: 10.5),
        ],
      ],
    );
  }

  Widget _notificationsCard() {
    if (_loadingNotifs) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: double.infinity, height: 14),
            const SizedBox(height: 8),
            const ShimmerBox(width: double.infinity, height: 14),
          ],
        ),
      );
    }
    if (_notifs.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.notifications_none,
        title: 'Aucune notification',
        message: "Les informations de l'école apparaîtront ici.",
      );
    }
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (int i = 0; i < _notifs.length; i++) ...<Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  _notifIcon(_notifs[i].type),
                  size: 15,
                  color: _notifs[i].isRead
                      ? HelmPalette.graphite500
                      : HelmPalette.navySite,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _notifs[i].title,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: _notifs[i].isRead
                              ? FontWeight.w600
                              : FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (_notifs[i].body.isNotEmpty)
                        Text(
                          _notifs[i].body,
                          style: TextStyle(
                            fontSize: 11,
                            color: HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (!_notifs[i].isRead)
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.only(top: 5),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: HelmPalette.crimson500,
                    ),
                  ),
              ],
            ),
            if (i < _notifs.length - 1) const Divider(height: 16),
          ],
        ],
      ),
    );
  }

  IconData _notifIcon(String type) {
    switch (type) {
      case 'ABSENCE':
        return Icons.event_busy;
      case 'EXAM':
      case 'EXAMEN':
        return Icons.description_outlined;
      case 'DISCIPLINE':
        return Icons.gavel_outlined;
      case 'MESSAGE':
        return Icons.chat_bubble_outline;
      default:
        return Icons.info_outline;
    }
  }
}

class _Kpi {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _Kpi(this.label, this.value, this.icon, this.color);
}

/// ⭐ 2026-12-16 — Frais AVEC réduction (parité web parent/page.tsx:193) :
///    breakdowns filtrés sur hasOverride ; repli : ancien endpoint
///    /parent/payments qui expose `reductionTotal` à la racine (le badge
///    reste correct dans le mode repli hors ligne).
List<Map<String, dynamic>> _reductionItems(Map<String, dynamic> p) {
  final dynamic raw = p['breakdowns'];
  if (raw is List) {
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (final dynamic b in raw) {
      if (b is Map<String, dynamic> && b['hasOverride'] == true) {
        out.add(b);
      }
    }
    if (out.isNotEmpty) return out;
  }
  final num legacy = _numOrNull(p['reductionTotal']) ?? 0;
  if (legacy > 0) {
    return <Map<String, dynamic>>[
      <String, dynamic>{'reductionAmount': legacy},
    ];
  }
  return const <Map<String, dynamic>>[];
}

num _num(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v) ?? 0;
  return 0;
}

num? _numOrNull(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}

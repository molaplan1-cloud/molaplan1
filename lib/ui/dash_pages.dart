/// R744–R750 (t358u): the dashboard builder – "Aloita valmiista pohjasta" (template gallery with
/// live previews), the look editor (palette, card style, corners, text size, background,
/// placement; fine tuning under "Edistyneet") and the entry sheet that leads to them.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../dashboard/dash_io.dart';
import '../dashboard/dash_preview.dart';
import '../dashboard/dash_style.dart';
import '../dashboard/dash_templates.dart';
import '../dashboard/kiosk.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../l10n/l10n.dart';
import 'app_scope.dart';

/// A room the home page should open (set after a template was applied or a room was copied).
final dashOpenRequest = ValueNotifier<String?>(null);

/// The entry point: "Pohjat ja ulkoasu" – templates, the look of this room, full screen.
Future<void> showDashBuilderSheet(
  BuildContext context, {
  Dashboard? dashboard,
}) async {
  final st = AppScope.read(context);
  final d = dashboard ?? st.config.dashboards.firstOrNull;
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tx(c, 'Pohjat ja ulkoasu', 'Templates and look'),
              style: Theme.of(c).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              tx(
                c,
                'Rakenna näyttävä näkymä muutamalla napautuksella. Hienosäädöt löytyvät Edistyneet-kohdasta.',
                'Build a polished dashboard in a few taps. Fine tuning is under Advanced.',
              ),
              style: Theme.of(c).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            _SheetChoice(
              key: const ValueKey('dash-choice-templates'),
              icon: Icons.auto_awesome_outlined,
              title: tx(
                c,
                'Aloita valmiista pohjasta',
                'Start from a template',
              ),
              desc: tx(
                c,
                'Valitse esikatselusta: täyttyy automaattisesti omilla laitteillasi.',
                'Pick from live previews: fills itself with your own devices.',
              ),
              onTap: () => Navigator.pop(c, 'templates'),
            ),
            if (d != null) ...[
              const SizedBox(height: 10),
              _SheetChoice(
                key: const ValueKey('dash-choice-look'),
                icon: Icons.palette_outlined,
                title: tx(
                  c,
                  'Muuta tämän näkymän ulkoasua',
                  'Change this room’s look',
                ),
                desc: tx(
                  c,
                  'Värit, korttien tyyli, kulmat, tekstin koko, tausta ja sijoittelu.',
                  'Colours, card style, corners, text size, background and placement.',
                ),
                onTap: () => Navigator.pop(c, 'look'),
              ),
            ],
            const SizedBox(height: 10),
            _SheetChoice(
              key: const ValueKey('dash-choice-account-look'),
              icon: Icons.cloud_sync_outlined,
              title: tx(
                c,
                'Tilin tyyli (kaikki laitteet)',
                'Account look (all devices)',
              ),
              desc: tx(
                c,
                'Sama väripaletti ja korttityyli verkossa, Windowsissa ja Androidissa. Laite voi ohittaa sen Edistyneet-kohdasta.',
                'The same palette and card style on web, Windows and Android. A device can opt out under Advanced.',
              ),
              onTap: () => Navigator.pop(c, 'account'),
            ),
            const SizedBox(height: 10),
            _SheetChoice(
              key: const ValueKey('dash-choice-kiosk'),
              icon: Icons.fullscreen,
              title: tx(c, 'Koko näyttö (kioskitila)', 'Full screen (kiosk)'),
              desc: tx(
                c,
                'Piilottaa valikot ja pitää näytön päällä – seinätabletille.',
                'Hides the menus and keeps the screen on – for a wall-mounted screen.',
              ),
              onTap: () => Navigator.pop(c, 'kiosk'),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || pick == null) return;
  switch (pick) {
    case 'templates':
      await showDashGallery(context, target: d);
    case 'look':
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => DashStylePage(dashboard: d!)),
      );
    case 'account':
      final anchor = d ?? AppScope.read(context).config.dashboards.first;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => DashStylePage(dashboard: anchor, account: true),
        ),
      );
    case 'kiosk':
      await Kiosk.instance.set(true);
  }
}

/// Tests switch the first-run prompt off (test/flutter_test_config.dart) unless they test it.
bool lookPromptEnabled = true;

/// R757 (t361u): the one-time "Valitse ulkoasu" prompt. Offers the palettes for the whole account
/// (cards and devices stay as they are); each tap shows the result straight away behind the sheet.
Future<void> showLookPrompt(BuildContext context) async {
  final st = AppScope.read(context);
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => AppScope(
      state: st,
      child: ListenableBuilder(
        listenable: st,
        builder: (c, _) {
          final lang = st.lang;
          final cur = st.defaultLook;
          final cs = Theme.of(c).colorScheme;
          return SafeArea(
            child: SingleChildScrollView(
              key: const ValueKey('look-prompt'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr(lang, 'Valitse ulkoasu', 'Choose a look'), style: Theme.of(c).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    tr(
                      lang,
                      'Ulkoasu tallentuu tiliisi ja näkyy samana verkossa, Windowsissa ja Androidissa. Kortit ja laitteet pysyvät ennallaan. Voit vaihtaa tai palauttaa sen myöhemmin kohdasta Pohjat.',
                      'The look is saved to your account and is the same on web, Windows and Android. Your cards and devices stay as they are. You can change or reset it later under Templates.',
                    ),
                    style: Theme.of(c).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _Swatch(
                        key: const ValueKey('look-prompt-default'),
                        label: tr(lang, 'Oletus', 'Default'),
                        selected: cur.palette == null,
                        colors: [cs.surfaceContainerHighest, cs.primary],
                        onTap: () => st.setDefaultLook({}),
                      ),
                      for (final p in dashPalettes)
                        _Swatch(
                          key: ValueKey('look-prompt-${p.id}'),
                          label: p.name(lang),
                          selected: cur.palette == p.id,
                          colors: [p.bg2, p.accent],
                          onTap: () => st.setDefaultLook((DashStyle()..palette = p.id).toJson()),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(tr(lang, 'Teema', 'Theme'), style: Theme.of(c).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (id, fi, en) in const [
                        ('system', 'Järjestelmän mukaan', 'Follow the system'),
                        ('light', 'Vaalea', 'Light'),
                        ('dark', 'Tumma', 'Dark'),
                      ])
                        ChoiceChip(
                          key: ValueKey('look-prompt-theme-$id'),
                          label: Text(tr(lang, fi, en)),
                          selected: st.themeChoice == id,
                          onSelected: (_) => st.setTheme(id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    key: const ValueKey('look-prompt-done'),
                    onPressed: () => Navigator.pop(c),
                    child: Text(tr(lang, 'Valmis', 'Done')),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('look-prompt-templates'),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: Text(tr(lang, 'Katso valmiit pohjat', 'See the templates')),
                    onPressed: () {
                      Navigator.pop(c);
                      showDashGallery(context, target: st.config.dashboards.firstOrNull);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _SheetChoice extends StatelessWidget {
  const _SheetChoice({
    super.key,
    required this.icon,
    required this.title,
    required this.desc,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String desc;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, size: 30, color: cs.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(desc, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Template gallery
// ---------------------------------------------------------------------------------------------

Future<void> showDashGallery(BuildContext context, {Dashboard? target}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => DashGalleryPage(target: target)),
    );

/// Creates a room from [t] (filled with the user's devices) next to [target] and asks the home
/// page to open it. Never touches the existing rooms.
Future<Dashboard> applyDashTemplate(
  AppState st,
  DashTemplate t,
  DashStyle style, {
  Dashboard? target,
  String? name,
}) async {
  final placeId = target?.placeId ?? st.config.places.firstOrNull?.id;
  final fill = fillTemplate(
    t,
    dashPoolFor(st, preferPlaceId: placeId),
    st.lang,
  );
  var title = (name ?? t.name(st.lang)).trim();
  if (title.isEmpty) title = t.name(st.lang);
  final taken = {
    for (final d in st.config.dashboards.where((d) => d.placeId == placeId))
      d.name.toLowerCase(),
  };
  var unique = title;
  for (var i = 2; taken.contains(unique.toLowerCase()); i++) {
    unique = '$title $i';
  }
  final i = target == null ? -1 : st.config.dashboards.indexOf(target);
  final d = await st.addDashboardWith(
    unique,
    placeId: placeId,
    style: style.toJson(),
    tiles: fill.tiles,
    index: i < 0 ? null : i + 1,
  );
  dashOpenRequest.value = d.id;
  return d;
}

String _fillSummary(BuildContext context, DashFill f) {
  final lang = langOf(context);
  final found = f.found == 0
      ? tr(
          lang,
          'Ei vielä sopivia laitteita – kello ja otsikot tulevat heti, loput täyttyvät kun lisäät laitteita.',
          'No matching devices yet – the clock and headings appear now, the rest fills in as you add devices.',
        )
      : tr(
          lang,
          '${f.found} korttia täyttyy laitteistasi.',
          '${f.found} cards fill from your devices.',
        );
  if (f.missing.isEmpty) return found;
  final miss = f.missing.take(4).map((c) => dashCapName(lang, c)).join(', ');
  return '$found ${tr(lang, 'Puuttuu', 'Missing')}: $miss.';
}

class DashGalleryPage extends StatelessWidget {
  const DashGalleryPage({super.key, this.target});
  final Dashboard? target;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final lang = st.lang;
    DashPool pool() => dashPoolFor(st, preferPlaceId: target?.placeId);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tx(context, 'Aloita valmiista pohjasta', 'Start from a template'),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final cols = box.maxWidth >= 1000 ? 3 : (box.maxWidth >= 620 ? 2 : 1);
          const gap = 16.0;
          final w = (box.maxWidth - 32 - gap * (cols - 1)) / cols;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                tx(
                  context,
                  'Valitse pohja. Se täyttyy omilla laitteillasi, eikä nykyisiä näkymiäsi muuteta – uusi näkymä syntyy niiden viereen. Voit muokata kaikkea jälkeenpäin.',
                  'Pick a template. It fills itself with your own devices and your current rooms stay as they are – a new room is made next to them. You can change everything afterwards.',
                ),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                tx(
                  context,
                  'Esikatselu näyttää esimerkkitietoja.',
                  'The previews show sample data.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final t in dashTemplates)
                    SizedBox(
                      width: w,
                      child: _TemplateCard(
                        key: ValueKey('dash-template-${t.id}'),
                        template: t,
                        fill: fillTemplate(t, pool(), lang),
                        target: target,
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    super.key,
    required this.template,
    required this.fill,
    required this.target,
  });
  final DashTemplate template;
  final DashFill fill;
  final Dashboard? target;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final lang = st.lang;
    final cs = Theme.of(context).colorScheme;
    final style = DashStyle.fromJson(template.style);
    Future<void> use() async {
      final d = await applyDashTemplate(st, template, style, target: target);
      if (!context.mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      showUndo(
        context,
        tx(
          context,
          'Näkymä ”${d.name}” luotu. ${_fillSummary(context, fill)}',
          'Room “${d.name}” created. ${_fillSummary(context, fill)}',
        ),
        () async {
          await st.deleteDashboard(d);
          dashOpenRequest.value = null;
        },
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) =>
                DashTemplatePage(template: template, target: target),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio:
                  template.previewSize.width / template.previewSize.height,
              child: IgnorePointer(
                child: DashPreview(
                  slots: template.slots,
                  style: style,
                  size: template.previewSize,
                  lang: lang,
                  density: st.config.tileDensity,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(template.icon, size: 20, color: cs.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          template.name(lang),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    template.desc(lang),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _fillSummary(context, fill),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: ValueKey('dash-preview-${template.id}'),
                          onPressed: () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DashTemplatePage(
                                template: template,
                                target: target,
                              ),
                            ),
                          ),
                          child: Text(tx(context, 'Esikatsele', 'Preview')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          key: ValueKey('dash-use-${template.id}'),
                          onPressed: use,
                          child: Text(tx(context, 'Käytä', 'Use')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// One template: big live preview + look
// ---------------------------------------------------------------------------------------------

class DashTemplatePage extends StatefulWidget {
  const DashTemplatePage({super.key, required this.template, this.target});
  final DashTemplate template;
  final Dashboard? target;

  @override
  State<DashTemplatePage> createState() => _DashTemplatePageState();
}

class _DashTemplatePageState extends State<DashTemplatePage> {
  late DashStyle _style = DashStyle.fromJson(widget.template.style);
  late DashDevice _device = MediaQuery.sizeOf(context).width < 600 ? DashDevice.phone : DashDevice.tablet;
  late final TextEditingController _name = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    final st = AppScope.read(context);
    setState(() => _busy = true);
    final fill = fillTemplate(
      widget.template,
      dashPoolFor(st, preferPlaceId: widget.target?.placeId),
      st.lang,
    );
    final d = await applyDashTemplate(
      st,
      widget.template,
      _style,
      target: widget.target,
      name: _name.text,
    );
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    showUndo(
      context,
      tx(
        context,
        'Näkymä ”${d.name}” luotu. ${_fillSummary(context, fill)}',
        'Room “${d.name}” created. ${_fillSummary(context, fill)}',
      ),
      () async {
        await st.deleteDashboard(d);
        dashOpenRequest.value = null;
      },
    );
  }

  /// R757 (t361u): only the look goes on the existing room; its cards and devices are untouched.
  Future<void> _useLookOnly() async {
    final st = AppScope.read(context);
    final target = widget.target!;
    final before = Map<String, dynamic>.from(target.style);
    await st.setDashboardStyle(target, _style.toJson());
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    showUndo(
      context,
      tx(context, 'Ulkoasu käytössä näkymässä ”${target.name}”. Kortit säilyivät.', 'Look applied to “${target.name}”. Your cards stayed.'),
      () => st.setDashboardStyle(target, before),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final lang = st.lang;
    final t = widget.template;
    final fill = fillTemplate(
      t,
      dashPoolFor(st, preferPlaceId: widget.target?.placeId),
      lang,
    );
    final preview = DashDeviceFrame(
      device: _device,
      child: DashPreview(
        slots: t.slots,
        style: _style,
        device: _device,
        lang: lang,
        density: st.config.tileDensity,
        interactive: true,
      ),
    );
    final panel = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(t.name(lang), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(t.desc(lang), style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 12),
        _FillCard(fill: fill, lang: lang),
        if (t.kiosk) ...[
          const SizedBox(height: 8),
          Text(
            tx(
              context,
              'Vinkki: ota käyttöön Koko näyttö -tila (Pohjat ja ulkoasu -valikosta).',
              'Tip: turn on Full screen mode (from the Templates and look menu).',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 16),
        Text(
          tx(context, 'Ulkoasu', 'Look'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        DashLookPanel(
          style: _style,
          onChanged: (s) => setState(() => _style = s),
          lang: lang,
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(() => _style = DashStyle.fromJson(t.style)),
          icon: const Icon(Icons.restart_alt),
          label: Text(
            tx(
              context,
              'Palauta pohjan oletusulkoasu',
              'Reset to the template’s look',
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('dash-template-name'),
          controller: _name,
          decoration: InputDecoration(
            labelText: tx(context, 'Näkymän nimi', 'Room name'),
            hintText: t.name(lang),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('dash-template-use'),
          onPressed: _busy ? null : _use,
          icon: const Icon(Icons.check),
          label: Text(
            tx(
              context,
              'Luo näkymä tästä pohjasta',
              'Create a room from this template',
            ),
          ),
        ),
        if (widget.target != null && widget.target!.tiles.isNotEmpty) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('dash-template-look-only'),
            onPressed: _busy ? null : _useLookOnly,
            icon: const Icon(Icons.palette_outlined),
            label: Text(
              tx(
                context,
                'Käytä vain ulkoasua nykyiseen näkymään',
                'Use only the look on the current room',
              ),
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          tx(
            context,
            'Laitteet kopioidaan uuteen näkymään. Nykyiset näkymäsi säilyvät ennallaan.',
            'Devices are copied into the new room. Your current rooms stay as they are.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(t.name(lang)),
        actions: [
          DashDevicePicker(
            device: _device,
            lang: lang,
            onChanged: (d) => setState(() => _device = d),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 900) {
            return Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: preview,
                  ),
                ),
                SizedBox(width: 380, child: panel),
              ],
            );
          }
          return Column(
            children: [
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: preview,
                ),
              ),
              Expanded(flex: 6, child: panel),
            ],
          );
        },
      ),
    );
  }
}

class _FillCard extends StatelessWidget {
  const _FillCard({required this.fill, required this.lang});
  final DashFill fill;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  fill.found > 0
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  size: 18,
                  color: cs.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    fill.found > 0
                        ? tr(
                            lang,
                            'Täyttyy omilla laitteillasi: ${fill.found} korttia',
                            'Fills with your devices: ${fill.found} cards',
                          )
                        : tr(
                            lang,
                            'Täyttyy, kun lisäät laitteita',
                            'Fills in once you add devices',
                          ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (fill.missing.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${tr(lang, 'Ei vielä löytynyt (jätetään pois siististi)', 'Not found yet (left out neatly)')}: '
                '${fill.missing.map((c) => dashCapName(lang, c)).join(', ')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A rounded "screen" around a preview.
class DashDeviceFrame extends StatelessWidget {
  const DashDeviceFrame({super.key, required this.device, required this.child});
  final DashDevice device;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = dashDeviceSize(device);
    return Center(
      child: AspectRatio(
        aspectRatio: s.width / s.height,
        child: Container(
          padding: EdgeInsets.all(device == DashDevice.desktop ? 6 : 10),
          decoration: BoxDecoration(
            color: const Color(0xFF111418),
            borderRadius: BorderRadius.circular(
              device == DashDevice.phone ? 28 : 16,
            ),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(
              device == DashDevice.phone ? 20 : 8,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class DashDevicePicker extends StatelessWidget {
  const DashDevicePicker({
    super.key,
    required this.device,
    required this.lang,
    required this.onChanged,
  });
  final DashDevice device;
  final String lang;
  final ValueChanged<DashDevice> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<DashDevice>(
      key: const ValueKey('dash-device-picker'),
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      segments: [
        for (final d in DashDevice.values)
          ButtonSegment(
            value: d,
            tooltip: dashDeviceLabel(lang, d),
            icon: Icon(switch (d) {
              DashDevice.phone => Icons.smartphone,
              DashDevice.tablet => Icons.tablet_mac,
              DashDevice.desktop => Icons.desktop_windows_outlined,
            }),
          ),
      ],
      selected: {device},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// The look panel (easy settings)
// ---------------------------------------------------------------------------------------------

const _bgSwatches = <int>[
  0xFF0B1020,
  0xFF000000,
  0xFF14281F,
  0xFF3B1F2C,
  0xFF0E4A5E,
  0xFF2A1A4A,
  0xFFF4F6FB,
  0xFFF8F2E8,
  0xFFE6ECF8,
  0xFFFFFFFF,
  0xFF1E2A44,
  0xFF2D2D2D,
];

class DashLookPanel extends StatelessWidget {
  const DashLookPanel({
    super.key,
    required this.style,
    required this.onChanged,
    required this.lang,
  });
  final DashStyle style;
  final ValueChanged<DashStyle> onChanged;
  final String lang;

  void _set(void Function(DashStyle s) f) {
    final s = style.copy();
    f(s);
    onChanged(s);
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(context, tr(lang, 'Värit', 'Colours')),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _Swatch(
              key: const ValueKey('dash-palette-app'),
              label: tr(lang, 'Oletus', 'Default'),
              selected: style.palette == null,
              colors: [cs.surfaceContainerHighest, cs.primary],
              onTap: () => _set((s) => s.palette = null),
            ),
            for (final p in dashPalettes)
              _Swatch(
                key: ValueKey('dash-palette-${p.id}'),
                label: p.name(lang),
                selected: style.palette == p.id,
                colors: [p.bg2, p.accent],
                onTap: () => _set((s) {
                  s.palette = p.id;
                  s.accent = null;
                }),
              ),
          ],
        ),
        _label(context, tr(lang, 'Kortin tyyli', 'Card style')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final id in dashCardStyles)
              ChoiceChip(
                key: ValueKey('dash-card-$id'),
                label: Text(dashCardLabel(lang, id)),
                selected: style.card == id,
                onSelected: (_) => _set((s) => s.card = id),
              ),
          ],
        ),
        _label(
          context,
          '${tr(lang, 'Kulmien pyöristys', 'Corner radius')}: ${style.radius.round()}',
        ),
        Slider(
          key: const ValueKey('dash-radius'),
          value: style.radius.clamp(0, 36),
          min: 0,
          max: 36,
          divisions: 18,
          onChanged: (v) => _set((s) => s.radius = v),
        ),
        _label(
          context,
          '${tr(lang, 'Tekstin koko', 'Text size')}: ${(style.fontScale * 100).round()} %',
        ),
        Slider(
          key: const ValueKey('dash-font'),
          value: style.fontScale.clamp(0.7, 1.6),
          min: 0.7,
          max: 1.6,
          divisions: 18,
          onChanged: (v) =>
              _set((s) => s.fontScale = double.parse(v.toStringAsFixed(2))),
        ),
        _label(context, tr(lang, 'Tausta', 'Background')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final id in dashBackgrounds)
              ChoiceChip(
                key: ValueKey('dash-bg-$id'),
                label: Text(dashBackgroundLabel(lang, id)),
                selected: style.bg == id,
                onSelected: (_) => _set((s) => s.bg = id),
              ),
          ],
        ),
        if (style.bg == 'color' || style.bg == 'gradient') ...[
          const SizedBox(height: 8),
          _Colors(
            selected: style.bgColor,
            onPick: (c) => _set((s) => s.bgColor = c),
          ),
          if (style.bg == 'gradient') ...[
            const SizedBox(height: 6),
            Text(
              tr(lang, 'Toinen väri', 'Second colour'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            _Colors(
              selected: style.bgColor2,
              onPick: (c) => _set((s) => s.bgColor2 = c),
            ),
          ],
        ],
        _label(context, tr(lang, 'Korttien sijoittelu', 'Card placement')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (id, fi, en) in const [
              ('', 'Sovelluksen koko', 'App size'),
              ('small', 'Pieni', 'Small'),
              ('normal', 'Normaali', 'Normal'),
              ('large', 'Suuri', 'Large'),
            ])
              ChoiceChip(
                key: ValueKey('dash-density-${id.isEmpty ? 'app' : id}'),
                label: Text(tr(lang, fi, en)),
                selected: (style.density ?? '') == id,
                onSelected: (_) =>
                    _set((s) => s.density = id.isEmpty ? null : id),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final id in dashAligns)
              ChoiceChip(
                key: ValueKey('dash-align-$id'),
                label: Text(dashAlignLabel(lang, id)),
                selected: style.align == id,
                onSelected: (_) => _set((s) => s.align = id),
              ),
          ],
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        width: 74,
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [colors[0], colors[0], colors[1]],
                ),
                border: Border.all(
                  color: selected ? cs.primary : cs.outlineVariant,
                  width: selected ? 3 : 1,
                ),
              ),
              child: selected ? Icon(Icons.check, color: colors[1]) : null,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _Colors extends StatelessWidget {
  const _Colors({required this.selected, required this.onPick});
  final int? selected;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final c in _bgSwatches)
          InkWell(
            onTap: () => onPick(c),
            customBorder: const CircleBorder(),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Color(c),
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected == c ? cs.primary : cs.outlineVariant,
                  width: selected == c ? 3 : 1,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// The look of one room
// ---------------------------------------------------------------------------------------------

/// The cards of a dashboard as sample slots (the user's real composition and sizes, sample data).
List<DashSlot> dashSlotsOf(AppState st, Dashboard d) {
  final grouped = {
    for (final g in d.tiles.where(isLayoutGroupCard)) ...layoutGroupChildren(g),
  };
  final out = <DashSlot>[];
  for (final t in d.tiles) {
    if (grouped.contains(t.id)) continue;
    final card = t.read['card'];
    if (card is String) {
      switch (card) {
        case 'bigclock':
          out.add(
            DashSlot(
              'bigclock',
              w2: t.w2,
              h2: t.h2,
              opts: {
                'showDate': t.read['showDate'] != false,
                'greeting': t.read['greeting'] == true,
                'bare': t.read['bare'] == true,
              },
            ),
          );
        case 'clock' || 'date':
          out.add(DashSlot('bigclock', w2: t.w2, h2: t.h2));
        case 'heading':
          out.add(
            DashSlot('heading', w2: t.w2, h2: t.h2, fi: t.title, en: t.title),
          );
        case 'status_row' || 'quick_buttons':
          out.add(
            DashSlot(
              card,
              w2: t.w2,
              h2: t.h2,
              count: layoutGroupChildren(t).length.clamp(2, 6),
            ),
          );
        default:
          out.add(DashSlot('temp', w2: t.w2, h2: t.h2));
      }
      continue;
    }
    final cap =
        dashCapOf(t, connectionType: st.connection(t.connectionId)?.type) ??
        'temp';
    out.add(
      DashSlot(
        cap,
        w2: t.w2,
        h2: t.h2,
        display:
            const {
              'ring',
              'bignum',
              'gauge',
              'trend',
              'gauge_trend',
            }.contains(t.display)
            ? t.display
            : null,
      ),
    );
  }
  return out;
}

class DashStylePage extends StatefulWidget {
  const DashStylePage({
    super.key,
    required this.dashboard,
    this.account = false,
  });
  final Dashboard dashboard;

  /// R751 (t360u): edit the account's look (every device, every room without its own look) –
  /// or this device's own look when it does not follow the account.
  final bool account;

  @override
  State<DashStylePage> createState() => _DashStylePageState();
}

class _DashStylePageState extends State<DashStylePage> {
  late DashStyle _style = widget.account
      ? AppScope.read(context).defaultLook
      : dashStyleOf(widget.dashboard);
  late DashDevice _device = MediaQuery.sizeOf(context).width < 600 ? DashDevice.phone : DashDevice.tablet;
  Timer? _save;
  AppState? _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.read(context);
  }

  Future<void> _write(AppState st, DashStyle s) => widget.account
      ? st.setDefaultLook(s.toJson())
      : st.setDashboardStyle(widget.dashboard, s.toJson());

  void _changed(DashStyle s) {
    setState(() => _style = s);
    _save?.cancel();
    final st = _app!;
    _save = Timer(const Duration(milliseconds: 250), () => _write(st, s));
  }

  @override
  void dispose() {
    if (_save?.isActive == true) {
      // The last change is still waiting: write it now.
      _save!.cancel();
      unawaited(_app == null ? Future<void>.value() : _write(_app!, _style));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final lang = st.lang;
    final d = widget.dashboard;
    final slots = () {
      final s = dashSlotsOf(st, d);
      return s.isEmpty ? dashSampleSlots : s;
    }();
    final preview = DashDeviceFrame(
      device: _device,
      child: DashPreview(
        slots: slots,
        style: _style,
        device: _device,
        lang: lang,
        density: st.config.tileDensity,
        interactive: true,
      ),
    );
    final panel = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          widget.account
              ? (st.config.followAccountStyle
                    ? tx(
                        context,
                        'Tämä tyyli tallentuu tilillesi ja näkyy samana verkossa, Windowsissa ja Androidissa. Näkymä, jolla on oma ulkoasu, käyttää omaansa.',
                        'This look is saved to your account and is the same on web, Windows and Android. A room with its own look keeps it.',
                      )
                    : tx(
                        context,
                        'Tämä laite ei seuraa tilin tyyliä: tämä ulkoasu koskee vain tätä laitetta.',
                        'This device does not follow the account’s look: this look applies to this device only.',
                      ))
              : tx(
                  context,
                  'Muutokset tallentuvat heti. Esikatselu käyttää esimerkkitietoja ja näkymäsi korttien kokoja.',
                  'Changes are saved right away. The preview uses sample data and your room’s card sizes.',
                ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        DashLookPanel(style: _style, onChanged: _changed, lang: lang),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => _changed(DashStyle()),
          icon: const Icon(Icons.restart_alt),
          label: Text(
            tx(
              context,
              'Palauta sovelluksen oma ulkoasu',
              'Reset to the app’s own look',
            ),
          ),
        ),
        const Divider(height: 28),
        _AdvancedLook(
          key: const ValueKey('dash-advanced'),
          dashboard: d,
          style: _style,
          onChanged: _changed,
          lang: lang,
          account: widget.account,
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.account
              ? (st.config.followAccountStyle
                    ? tx(context, 'Tilin tyyli', 'Account look')
                    : tx(context, 'Tämän laitteen tyyli', 'This device’s look'))
              : '${tx(context, 'Ulkoasu', 'Look')} · ${d.name}',
        ),
        actions: [
          DashDevicePicker(
            device: _device,
            lang: lang,
            onChanged: (v) => setState(() => _device = v),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 900) {
            return Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: preview,
                  ),
                ),
                SizedBox(width: 400, child: panel),
              ],
            );
          }
          return Column(
            children: [
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: preview,
                ),
              ),
              Expanded(flex: 6, child: panel),
            ],
          );
        },
      ),
    );
  }
}

String? _hexOf(int? c) => c == null
    ? null
    : '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

int? _parseHex(String text) {
  var s = text.trim().replaceFirst('#', '');
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (s.length != 6) return null;
  final v = int.tryParse(s, radix: 16);
  return v == null ? null : 0xFF000000 | v;
}

/// "Edistyneet": exact grid size, margins, colour values, JSON export/import, copy, default room.
class _AdvancedLook extends StatefulWidget {
  const _AdvancedLook({
    super.key,
    required this.dashboard,
    required this.style,
    required this.onChanged,
    required this.lang,
    this.account = false,
  });
  final bool account;
  final Dashboard dashboard;
  final DashStyle style;
  final ValueChanged<DashStyle> onChanged;
  final String lang;

  @override
  State<_AdvancedLook> createState() => _AdvancedLookState();
}

class _AdvancedLookState extends State<_AdvancedLook> {
  late final _accent = TextEditingController(
    text: _hexOf(widget.style.accent) ?? '',
  );
  late final _bg1 = TextEditingController(
    text: _hexOf(widget.style.bgColor) ?? '',
  );
  late final _bg2 = TextEditingController(
    text: _hexOf(widget.style.bgColor2) ?? '',
  );

  @override
  void dispose() {
    _accent.dispose();
    _bg1.dispose();
    _bg2.dispose();
    super.dispose();
  }

  void _set(void Function(DashStyle s) f) {
    final s = widget.style.copy();
    f(s);
    widget.onChanged(s);
  }

  Future<void> _export({required bool cards}) async {
    final text = exportDashboardJson(widget.dashboard, withCards: cards);
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          cards
              ? tx(c, 'Vie koko näkymä (JSON)', 'Export the whole room (JSON)')
              : tx(c, 'Vie ulkoasu (JSON)', 'Export the look (JSON)'),
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (c.mounted) {
                showSnack(
                  c,
                  tx(c, 'Kopioitu leikepöydälle.', 'Copied to the clipboard.'),
                );
              }
            },
            child: Text(tx(c, 'Kopioi', 'Copy')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(tx(c, 'Sulje', 'Close')),
          ),
        ],
      ),
    );
  }

  Future<void> _import() async {
    final st = AppScope.read(context);
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tx(c, 'Tuo JSON', 'Import JSON')),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tx(
                  c,
                  'Liitä tähän aiemmin viety ulkoasu tai koko näkymä. Ulkoasu korvaa tämän näkymän ulkoasun; koko näkymä tulee uutena näkymänä.',
                  'Paste a look or a whole room you exported earlier. A look replaces this room’s look; a whole room becomes a new room.',
                ),
                style: Theme.of(c).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('dash-import-text'),
                controller: ctl,
                minLines: 6,
                maxLines: 10,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final clip = await Clipboard.getData(Clipboard.kTextPlain);
              if (clip?.text != null) ctl.text = clip!.text!;
            },
            child: Text(tx(c, 'Liitä leikepöydältä', 'Paste from clipboard')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(tx(c, 'Peruuta', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctl.text),
            child: Text(tx(c, 'Tuo', 'Import')),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (text == null || !mounted) return;
    final r = await importDashboardJson(st, text, widget.dashboard);
    if (!mounted) return;
    if (!r.ok) {
      showSnack(context, tx(context, r.error!.$1, r.error!.$2), error: true);
    } else if (r.created != null) {
      dashOpenRequest.value = r.created!.id;
      showSnack(
        context,
        tx(
          context,
          'Näkymä ”${r.created!.name}” tuotu.',
          'Room “${r.created!.name}” imported.',
        ),
        kind: SnackKind.success,
      );
    } else {
      widget.onChanged(dashStyleOf(widget.dashboard));
      showSnack(
        context,
        tx(context, 'Ulkoasu tuotu.', 'Look imported.'),
        kind: SnackKind.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final lang = widget.lang;
    final s = widget.style;
    final d = widget.dashboard;
    final isStart = st.config.startView == d.id;
    Widget hex(
      TextEditingController c,
      String label,
      ValueChanged<int?> apply,
    ) => TextField(
      controller: c,
      decoration: InputDecoration(labelText: label, hintText: '#RRGGBB'),
      onSubmitted: (v) => apply(v.trim().isEmpty ? null : _parseHex(v)),
      onTapOutside: (_) =>
          apply(c.text.trim().isEmpty ? null : _parseHex(c.text)),
    );
    return ExpansionTile(
      key: const ValueKey('dash-advanced-tile'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        tx(context, 'Edistyneet', 'Advanced'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      subtitle: Text(
        tx(
          context,
          'Tarkat mitat, väriarvot, vienti ja tuonti',
          'Exact sizes, colour values, export and import',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      children: [
        if (widget.account)
          SwitchListTile(
            key: const ValueKey('dash-follow-account'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              tx(context, 'Seuraa tilin tyyliä', 'Follow the account’s look'),
            ),
            subtitle: Text(
              tx(
                context,
                'Pois päältä tämä laite käyttää omaa tyyliään eikä muuta muiden laitteiden tyyliä.',
                'Off: this device uses its own look and does not change the look on your other devices.',
              ),
            ),
            value: st.config.followAccountStyle,
            onChanged: (v) async {
              await st.setFollowAccountStyle(v);
              widget.onChanged(st.defaultLook);
            },
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '${tr(lang, 'Sarakkeet', 'Columns')}: ${s.cols == 0 ? tr(lang, 'automaattinen', 'automatic') : s.cols}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        Slider(
          key: const ValueKey('dash-cols'),
          value: s.cols.toDouble(),
          min: 0,
          max: 12,
          divisions: 12,
          onChanged: (v) => _set((x) => x.cols = v.round()),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '${tr(lang, 'Korttien väli', 'Gap between cards')}: ${s.gap == 0 ? tr(lang, 'automaattinen', 'automatic') : '${s.gap.round()} px'}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        Slider(
          key: const ValueKey('dash-gap'),
          value: s.gap,
          min: 0,
          max: 32,
          divisions: 32,
          onChanged: (v) => _set((x) => x.gap = v),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '${tr(lang, 'Sisällön enimmäisleveys', 'Widest content')}: ${s.maxWidth == 0 ? tr(lang, 'koko näyttö', 'whole screen') : '${s.maxWidth.round()} px'}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        Slider(
          key: const ValueKey('dash-maxwidth'),
          value: s.maxWidth,
          min: 0,
          max: 2000,
          divisions: 40,
          onChanged: (v) => _set((x) => x.maxWidth = v),
        ),
        const SizedBox(height: 8),
        hex(
          _accent,
          tr(lang, 'Korostusväri', 'Accent colour'),
          (v) => _set((x) => x.accent = v),
        ),
        const SizedBox(height: 8),
        hex(
          _bg1,
          tr(
            lang,
            'Taustaväri (vain Väri / Liukuväri)',
            'Background colour (Colour / Gradient only)',
          ),
          (v) => _set((x) => x.bgColor = v),
        ),
        const SizedBox(height: 8),
        hex(
          _bg2,
          tr(lang, 'Liukuvärin toinen väri', 'Second gradient colour'),
          (v) => _set((x) => x.bgColor2 = v),
        ),
        const SizedBox(height: 12),
        if (!widget.account)
          SwitchListTile(
            key: const ValueKey('dash-start-view'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              tx(
                context,
                'Oletusnäkymä tällä laitteella',
                'Start room on this device',
              ),
            ),
            subtitle: Text(
              tx(
                context,
                'Sovellus avautuu tähän näkymään.',
                'The app opens in this room.',
              ),
            ),
            value: isStart,
            onChanged: (v) => st.setStartView(v ? d.id : null),
          ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!widget.account)
              OutlinedButton.icon(
                key: const ValueKey('dash-copy-room'),
                icon: const Icon(Icons.copy_all_outlined),
                label: Text(tx(context, 'Kopioi näkymä', 'Copy this room')),
                onPressed: () async {
                  final c = await duplicateDashboard(
                    st,
                    d,
                    tx(context, '(kopio)', '(copy)'),
                  );
                  dashOpenRequest.value = c.id;
                  if (context.mounted) {
                    showSnack(
                      context,
                      tx(
                        context,
                        'Näkymä kopioitu: ${c.name}.',
                        'Room copied: ${c.name}.',
                      ),
                      kind: SnackKind.success,
                    );
                  }
                },
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.ios_share),
              label: Text(tx(context, 'Vie ulkoasu', 'Export look')),
              onPressed: () => _export(cards: false),
            ),
            if (!widget.account)
              OutlinedButton.icon(
                icon: const Icon(Icons.ios_share),
                label: Text(
                  tx(context, 'Vie koko näkymä', 'Export whole room'),
                ),
                onPressed: () => _export(cards: true),
              ),
            OutlinedButton.icon(
              key: const ValueKey('dash-import'),
              icon: const Icon(Icons.download_outlined),
              label: Text(tx(context, 'Tuo JSON', 'Import JSON')),
              onPressed: _import,
            ),
            if (!widget.account)
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_outlined),
                label: Text(
                  tx(context, 'Käytä kaikissa näkymissä', 'Use in all rooms'),
                ),
                onPressed: () async {
                  final ok = await confirmDialog(
                    context,
                    tx(
                      context,
                      'Käytetäänkö ulkoasua kaikissa näkymissä?',
                      'Use this look in all rooms?',
                    ),
                    tx(
                      context,
                      'Jokaisen näkymän nykyinen ulkoasu korvataan tällä. Kortit eivät muutu.',
                      'Every room’s current look is replaced by this one. Cards do not change.',
                    ),
                    ok: tx(context, 'Käytä', 'Use'),
                  );
                  if (!ok) return;
                  for (final room in st.config.dashboards) {
                    await st.setDashboardStyle(room, s.toJson());
                  }
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          tx(
            context,
            'Vienti ei sisällä salasanoja eikä tunnuksia.',
            'Exports never contain passwords or credentials.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

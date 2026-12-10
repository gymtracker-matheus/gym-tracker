// GYM TRACKER V1 — Diagnóstico de toque (R002-P02).
//
// Compara três posições de cada toque:
//   • o centro do alvo desenhado (onde o usuário mirou);
//   • a posição que o Flutter recebeu (cruz verde);
//   • a posição que o navegador registrou (clientX/clientY, cruz vermelha).
// Se o desenho e os toques estiverem alinhados, as três coincidem (desvio de poucos pixels).
// Não lê nem grava dados do usuário; as medidas ficam só na tela.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../web/pwa_bridge.dart';

class TouchDiagnosticsScreen extends StatefulWidget {
  const TouchDiagnosticsScreen({super.key});

  @override
  State<TouchDiagnosticsScreen> createState() => _TouchDiagnosticsScreenState();
}

class _Hit {
  _Hit(this.target, this.flutterLocal, this.flutterGlobal, this.dom);
  final int target; // índice do alvo mais próximo
  final Offset flutterLocal;
  final Offset flutterGlobal;
  final Offset? dom; // clientX/clientY do navegador
}

class _TouchDiagnosticsScreenState extends State<TouchDiagnosticsScreen> {
  final List<_Hit> _hits = [];
  Map<String, dynamic> _info = const {};
  List<Offset> _targets = const [];

  static const _radius = 26.0;

  void _readInfo() {
    final raw = PwaBridge.instance.viewportJson();
    if (raw == null) return;
    try {
      _info = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {}
  }

  Offset? _domPoint() {
    final p = _info['pointer'];
    if (p is! Map) return null;
    final x = (p['clientX'] as num?)?.toDouble();
    final y = (p['clientY'] as num?)?.toDouble();
    return x == null || y == null ? null : Offset(x, y);
  }

  void _onDown(PointerDownEvent e) {
    _readInfo();
    var best = 0;
    var bestD = double.infinity;
    for (var i = 0; i < _targets.length; i++) {
      final d = (_targets[i] - e.localPosition).distance;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    setState(() {
      _hits.insert(0, _Hit(best, e.localPosition, e.position, _domPoint()));
      if (_hits.length > 12) _hits.removeLast();
    });
  }

  String _f(Offset? o) => o == null ? '—' : '(${o.dx.toStringAsFixed(1)}, ${o.dy.toStringAsFixed(1)})';

  @override
  void initState() {
    super.initState();
    _readInfo();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = _hits.isEmpty ? null : _hits.first;
    final mq = MediaQuery.of(context);
    String line(String k) => '$k=${_info[k]}';
    final metrics = [
      'tela ${_info['screenW']}×${_info['screenH']} · janela ${_info['innerW']}×${_info['innerH']} · '
          'doc ${_info['docW']}×${_info['docH']}',
      'visualViewport ${_info['vvW']}×${_info['vvH']} topo=${_info['vvTop']} escala=${_info['vvScale']} · ${line('scrollY')}',
      'flutter-view topo=${_info['viewTop']} altura=${_info['viewH']} · dpr=${_info['dpr']} · '
          'instalado=${_info['standalone']}',
      'área segura css=${_info['safeRaw']} usada: topo=${_info['safeTop']} base=${_info['safeBottom']} '
          'faixa inferior vazia (iOS)=${_info['bottomGap']}',
      'MediaQuery padding topo=${mq.padding.top.toStringAsFixed(1)} base=${mq.padding.bottom.toStringAsFixed(1)} · tamanho=${mq.size.width.toStringAsFixed(0)}×${mq.size.height.toStringAsFixed(0)}',
      'viewport="${_info['viewport']}" · correções=${_info['viewportFixes']} · rolagens desfeitas=${_info['scrollResets']}',
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Diagnóstico de toque')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Toque no centro de cada círculo. Verde: onde o app recebeu o toque. Vermelho: onde o '
              'navegador registrou. Alinhado = desvio de poucos pixels.',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth, h = box.maxHeight;
                _targets = [
                  for (final fy in const [0.08, 0.5, 0.92])
                    for (final fx in const [0.12, 0.5, 0.88]) Offset(w * fx, h * fy),
                ];
                return Listener(
                  key: const Key('gt-touch-area'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _onDown,
                  child: CustomPaint(
                    size: Size(w, h),
                    painter: _TouchPainter(
                      targets: _targets,
                      radius: _radius,
                      hits: _hits,
                      color: cs.primary,
                      grid: cs.outlineVariant,
                    ),
                  ),
                );
              },
            ),
          ),
          // Altura fixa (com rolagem interna): a área dos alvos não muda quando o texto muda.
          Container(
            key: const Key('gt-touch-report'),
            height: 210,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            color: cs.surfaceContainerHighest,
            child: SingleChildScrollView(
              child: DefaultTextStyle(
                style: TextStyle(fontSize: 11, height: 1.35, color: cs.onSurface, fontFamily: 'monospace'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (last == null) ...[
                      const Text('Nenhum toque ainda.', style: TextStyle(fontWeight: FontWeight.w700)),
                      const Text('app (global) — · navegador — · diferença —'),
                    ] else ...[
                      Semantics(
                        label: 'desvio do alvo',
                        child: Text(
                          'Alvo ${last.target + 1}: desvio app × centro do alvo = '
                          '${_f(last.flutterLocal - _targets[last.target])}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        'app (global) ${_f(last.flutterGlobal)} · navegador ${_f(last.dom)} · '
                        'diferença ${last.dom == null ? '—' : _f(last.flutterGlobal - last.dom!)}',
                      ),
                    ],
                    const SizedBox(height: 4),
                    for (final m in metrics) Text(m),
                    Text('${_info['ua'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TouchPainter extends CustomPainter {
  _TouchPainter({
    required this.targets,
    required this.radius,
    required this.hits,
    required this.color,
    required this.grid,
  });
  final List<Offset> targets;
  final double radius;
  final List<_Hit> hits;
  final Color color;
  final Color grid;

  void _cross(Canvas c, Offset p, Color col) {
    final pen = Paint()
      ..color = col
      ..strokeWidth = 2;
    c.drawLine(p - const Offset(9, 0), p + const Offset(9, 0), pen);
    c.drawLine(p - const Offset(0, 9), p + const Offset(0, 9), pen);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final dot = Paint()..color = color;
    for (final t in targets) {
      canvas.drawCircle(t, radius, ring);
      canvas.drawCircle(t, 3, dot);
    }
    for (var i = hits.length - 1; i >= 0; i--) {
      final h = hits[i];
      final fade = i == 0 ? 1.0 : 0.35;
      // origem da área na tela = posição global − posição local do mesmo toque
      final origin = h.flutterGlobal - h.flutterLocal;
      if (h.dom != null) _cross(canvas, h.dom! - origin, Colors.red.withValues(alpha: fade));
      _cross(canvas, h.flutterLocal, Colors.green.withValues(alpha: fade));
    }
  }

  @override
  bool shouldRepaint(covariant _TouchPainter old) => true;
}

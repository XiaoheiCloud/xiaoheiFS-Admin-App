import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opensource_adminapp/screens/catalog/provider_options.dart';

void main() {
  const sys = {
    'key': 'system_disk_size',
    'name': '系统盘',
    'type': 'integer',
    'change': 'increase_only',
    'min': 1,
    'max': 200,
  };
  const caps = {
    'provider': {
      'fields': [
        sys,
        {
          'key': 'fixed',
          'name': '磁盘类型',
          'type': 'select',
          'options': ['ssd', 'nvme'],
          'change': 'fixed',
        },
        {
          'key': 'enable',
          'name': '独立 IP',
          'type': 'boolean',
          'change': 'free',
          'default': true,
        },
        {
          'key': 'rate',
          'name': '比例',
          'type': 'number',
          'change': 'decrease_only',
          'default': 2,
        },
      ],
    },
  };
  test('retains retired keys and only submits explicit edits', () {
    final p = PlanOptions(caps, {'legacy': true});
    expect(p.payload, isEmpty);
    p.edit(sys, '12.5');
    expect(p.problem(50), isNotNull);
    p.edit(sys, '20');
    expect(p.problem(10), isNotNull);
    expect(p.problem(80), isNull);
    expect(p.payload['provider_values'], {
      'legacy': true,
      'system_disk_size': 20,
    });
    final offline = PlanOptions({'provider_unavailable': true}, {'legacy': 1});
    offline.values.clear();
    expect(offline.payload, isEmpty);
  });
  test('instance change constraints include defaults and disk caps', () {
    final p = PlanOptions(caps, {
      'system_disk_size': 40,
      'fixed': 'ssd',
    }, instance: true);
    expect(p.problem(30, previous: 60), isNotNull);
    p.edit(sys, '20');
    expect(p.problem(80), isNotNull);
    p.edit(sys, '50');
    expect(p.problem(80), isNull);
    p.values['fixed'] = 'nvme';
    expect(p.problem(80), isNotNull);
    p.values['fixed'] = 'ssd';
    p.values['rate'] = 2.5;
    expect(p.problem(80), isNotNull);
    p.values['rate'] = 1.5;
    expect(p.problem(80), isNull);
  });
  test('provider and administrator protocol limits cannot be overridden', () {
    final p = FeaturePolicy({
      'disabled': ['backup'],
      'disabled_protocols': ['udp'],
      'provider': {
        'disabled': ['panel_login'],
      },
    });
    expect(p.locked('tcp+udp'), true);
    expect(p.locked('tcp'), false);
    expect(p.blocked('panel_login'), true);
    expect(p.payload['disabled'], ['backup']);
    expect(p.payload['refund_enabled'], isNull);
  });
  test('node filters enforce unique areas and nodes', () {
    expect(validNodes('4=7,9;8=7'), true);
    expect(validNodes(''), true);
    for (final t in ['0=1', '1=', '1=3,3', '1=2;1=4', '1=1.2']) {
      expect(validNodes(t), false);
    }
  });
  testWidgets(
    'narrow instance editor shows grouped fields and keeps fixed values read-only',
    (t) async {
      final c = TextEditingController(text: '80');
      addTearDown(c.dispose);
      final p = PlanOptions(caps, {
        'fixed': 'ssd',
        'system_disk_size': 30,
      }, instance: true);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 230,
                child: ProviderFields(p, disk: c, bandwidth: c, ports: c),
              ),
            ),
          ),
        ),
      );
      expect(find.text('ssd'), findsOneWidget);
      expect(find.text('数据盘 50 GB'), findsOneWidget);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(p.values['enable'], false);
      c.text = '20';
      await t.pump();
      expect(find.text('系统盘超出总容量'), findsOneWidget);
    },
  );
}

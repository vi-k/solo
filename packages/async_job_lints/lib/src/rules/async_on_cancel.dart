import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';

import '../context.dart';

/// Reports a callback of `ctx.onCancel` or of `onCancel:` of `ctx.join`
/// that returns a future: the callback is synchronous, and nobody awaits
/// that future or hears its failure.
class AsyncOnCancel extends AnalysisRule {
  /// The diagnostic this rule reports.
  static const LintCode code = LintCode(
    'async_on_cancel',
    'Nobody awaits the future this onCancel callback returns, and its '
        'failure goes past every observer.',
    correctionMessage:
        'Keep the callback synchronous, and hand asynchronous work to the '
        "core: 'ctx.onCancel(() => ctx.unattended(device.stop))'.",
  );

  /// Creates the rule.
  AsyncOnCancel()
    : super(
        name: 'async_on_cancel',
        description:
            'A cancel callback is synchronous: the future an async one '
            'returns is awaited by nobody.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _Visitor(this));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _Visitor(this.rule);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (name != 'onCancel' && name != 'join') return;
    if (!isFromJobPackages(node.methodName.element) ||
        !isJobContext(node.realTarget?.staticType)) {
      return;
    }
    final callback = name == 'onCancel'
        ? firstPositional(node.argumentList)
        : namedValue(node.argumentList, 'onCancel');
    if (callback != null) _check(callback.unParenthesized);
  }

  void _check(Expression callback) {
    if (callback is FunctionExpression) {
      final body = callback.body;
      final keyword = body.keyword;
      if (body.isAsynchronous && keyword != null) {
        rule.reportAtToken(keyword);
      } else if (returnedValues(body).any((v) => _isFuture(v.staticType))) {
        rule.reportAtNode(callback);
      }
      return;
    }
    final type = callback.staticType;
    if (type is FunctionType && _isFuture(type.returnType)) {
      rule.reportAtNode(callback);
    }
  }

  /// Whether [type] is `Future`, `FutureOr` or a subtype of `Future`.
  static bool _isFuture(DartType? type) {
    if (type is! InterfaceType) return false;
    return type.isDartAsyncFuture ||
        type.isDartAsyncFutureOr ||
        type.allSupertypes.any((t) => t.isDartAsyncFuture);
  }
}

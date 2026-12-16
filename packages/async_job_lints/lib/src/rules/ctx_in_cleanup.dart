import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../context.dart';
import '../plugin_on_top.dart';

/// Reports a member of the context that throws `StateError` when called in
/// the job's cleanup.
class CtxInCleanup extends AnalysisRule {
  /// The diagnostic this rule reports.
  static const LintCode code = LintCode(
    'ctx_in_cleanup',
    "'{0}.{1}' throws in cleanup: the body is gone.",
    correctionMessage:
        "Use a plain 'await' here; in cleanup the context only takes "
        "'onDispose', 'onDiscard', 'disown', 'log' and 'unattended'.",
    severity: DiagnosticSeverity.WARNING,
  );

  /// The members that throw while the engine runs the cleanup.
  static const _throwing = {...coreCheckpoints, 'onCancel', 'start', 'each'};

  /// Creates the rule.
  ///
  /// The checkpoints [onTop] adds are reported as those of `JobContext` are.
  CtxInCleanup({this.onTop = const PluginOnTop()})
    : super(
        name: 'ctx_in_cleanup',
        description:
            'Cleanup runs after the body, where the waiting members of the '
            'context throw.',
      );

  /// What the plugin on top knows of the contexts of its package.
  final PluginOnTop onTop;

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
  final CtxInCleanup rule;

  _Visitor(this.rule);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    for (final AstNode argument in node.argumentList.arguments) {
      final value = argumentValue(argument);
      final ctx = cleanupContext(value);
      if (ctx == null) continue;
      for (final function in _picked(value)) {
        function.body.accept(_Cleanup(rule, ctx));
      }
    }
  }

  /// The functions [value] gives: itself, or each branch of a condition
  /// that picks one, `flag ? () => a() : () => b()`.
  static Iterable<FunctionExpression> _picked(Expression value) sync* {
    final node = value.unParenthesized;
    if (node is ConditionalExpression) {
      yield* _picked(node.thenExpression);
      yield* _picked(node.elseExpression);
      return;
    }
    final function = functionOf(value);
    if (function != null) yield function;
  }
}

class _Cleanup extends RecursiveAstVisitor<void> {
  final CtxInCleanup rule;
  final Element ctx;

  _Cleanup(this.rule, this.ctx);

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A cleanup registered inside this one is scanned on its own.
    if (cleanupContext(node) == ctx) return;
    super.visitFunctionExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (callsOn(node, ctx, CtxInCleanup._throwing) ||
        callsAddedCheckpoint(
          node,
          ctx,
          node.realTarget?.staticType,
          rule.onTop,
        )) {
      _report(node, node.methodName.name);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    _read(node);
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    _read(node);
    super.visitPropertyAccess(node);
  }

  void _read(Expression node) {
    final member = checkpointRead(node, ctx, rule.onTop);
    if (member != null) _report(node, member);
  }

  void _report(AstNode node, String member) =>
      rule.reportAtNode(node, arguments: [ctx.displayName, member]);
}

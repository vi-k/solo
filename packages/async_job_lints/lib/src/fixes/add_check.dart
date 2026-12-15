import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_plugin/utilities/fixes/fixes.dart';

import '../context.dart';

/// Makes `ctx.check();` the first line of a catch reported by
/// `catch_without_check`, with `ctx` the context of the job body, or
/// `ctx?.check();` when the context may be `null`.
///
/// Where the body declares the name of the context again, in a variable, a
/// pattern, a parameter or a local function, there is no fix: the name may
/// stand for something else at the catch.
class AddCheck extends ResolvedCorrectionProducer {
  static const _kind = FixKind(
    'async_job_lints.fix.addCheck',
    50,
    "Add '{0}.check();' as the first line of the catch",
  );

  /// Creates the fix in [context].
  AddCheck({required super.context});

  @override
  CorrectionApplicability get applicability =>
      CorrectionApplicability.singleLocation;

  @override
  List<String>? get fixArguments {
    final ctx = _context;
    return ctx == null ? null : [_receiver(ctx)];
  }

  @override
  FixKind get fixKind => _kind;

  CatchClause? get _clause => node.thisOrAncestorOfType<CatchClause>();

  Element? get _context {
    final clause = _clause;
    return clause == null ? null : bodyContextAround(clause);
  }

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final clause = _clause;
    final ctx = _context;
    if (clause == null || ctx == null) return;
    // At the top of the block the name may stand for something else, and
    // so it may anywhere the body declares it again.
    if (_shadowedAround(clause, ctx)) return;
    final block = clause.body;
    final open = block.leftBracket;
    final statements = block.statements;
    final eol = utils.endOfLine;
    // The indent of the first statement when it has a line of its own, and
    // one level deeper than the line of the brace otherwise.
    final indent =
        statements.isNotEmpty && !_onLineOf(open, statements.first.offset)
        ? utils.getLinePrefix(statements.first.offset)
        : utils.getLinePrefix(open.offset) + utils.oneIndent;
    // `{}` opens up, so the brace that closes it gets a line of its own.
    final close =
        statements.isEmpty && _onLineOf(open, block.rightBracket.offset)
        ? '$eol${utils.getLinePrefix(open.offset)}'
        : '';
    await builder.addDartFileEdit(file, (builder) {
      builder.addSimpleInsertion(
        open.end,
        '$eol$indent${_receiver(ctx)}.check();$close',
      );
    });
  }

  /// The name of [ctx] with `?` when its type admits `null`: the check is
  /// then `ctx?.check()`.
  static String _receiver(Element ctx) =>
      ctx is VariableElement && isNullable(ctx.type)
      ? '${ctx.displayName}?'
      : ctx.displayName;

  /// Whether the name of [ctx] is declared again anywhere in the body of
  /// [ctx] around [clause]: a parameter, a type parameter, a variable, a
  /// variable of a pattern, of a loop or of a catch, or a local function.
  /// Where it may stand for something else at the catch, no fix is offered
  /// rather than a wrong one.
  static bool _shadowedAround(CatchClause clause, Element ctx) {
    for (AstNode? at = clause; at != null; at = at.parent) {
      final first = switch (at) {
        MethodDeclaration(:final parameters) ||
        FunctionExpression(
          :final parameters,
        ) => parameters?.parameters.firstOrNull?.declaredFragment?.element,
        _ => null,
      };
      if (first != ctx) continue;
      final declarations = _Declarations(ctx);
      at.accept(declarations);
      return declarations.found;
    }
    return false;
  }

  /// Whether [offset] is on the line of [open].
  bool _onLineOf(Token open, int offset) {
    final lines = unitResult.lineInfo;
    return lines.getLocation(open.offset).lineNumber ==
        lines.getLocation(offset).lineNumber;
  }
}

/// Finds a declaration of the name of [ctx] other than [ctx] itself.
class _Declarations extends RecursiveAstVisitor<void> {
  final Element ctx;

  bool found = false;

  _Declarations(this.ctx);

  void _check(Token? name, Element? element) {
    if (name?.lexeme == ctx.displayName && element != ctx) found = true;
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final parameter in node.parameters) {
      _check(parameter.name, parameter.declaredFragment?.element);
    }
    super.visitFormalParameterList(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    _check(node.name, node.declaredFragment?.element);
    super.visitVariableDeclaration(node);
  }

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    _check(node.name, node.declaredFragment?.element);
    super.visitDeclaredVariablePattern(node);
  }

  @override
  void visitDeclaredIdentifier(DeclaredIdentifier node) {
    _check(node.name, node.declaredFragment?.element);
    super.visitDeclaredIdentifier(node);
  }

  @override
  void visitCatchClauseParameter(CatchClauseParameter node) {
    _check(node.name, node.declaredFragment?.element);
    super.visitCatchClauseParameter(node);
  }

  @override
  void visitTypeParameter(TypeParameter node) {
    _check(node.name, node.declaredFragment?.element);
    super.visitTypeParameter(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _check(node.name, node.declaredFragment?.element);
    super.visitFunctionDeclaration(node);
  }
}

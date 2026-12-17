// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:solo_lints/src/rules/stale_emit.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(StaleEmitTest);
  });
}

/// A state with what the jobs below write.
const _state = '''
import 'package:solo/solo.dart';

final class Feed {
  const Feed();

  Feed confirm(String post) => this;

  Feed withPosts(List<String> posts) => this;

  Feed get settled => this;

  Feed? get previous => this;
}

Future<void> send(String post) async {}

Future<Feed> fetchFeed() async => const Feed();

Future<List<String>> fetchPosts() async => const [];

Stream<String> posts() async* {}
''';

/// A controller of two lanes, to be completed.
const _feed =
    '''
$_state
final class Likes extends SoloLanes<Feed> {
  Likes() : super(const Feed()) {
    _reload = lane('reload');
    _likes = lane('likes');
  }

  late final SoloLane<Feed> _reload;
  late final SoloLane<Feed> _likes;
''';

/// A controller of two lanes over a record state, to be completed.
const _counts = '''
import 'package:solo/solo.dart';

typedef Counts = ({int taps, int loads});

Future<void> send(String what) async {}

final class Counter extends SoloLanes<Counts> {
  Counter() : super((taps: 0, loads: 0)) {
    _taps = lane('taps');
  }

  late final SoloLane<Counts> _taps;
''';

@reflectiveTest
class StaleEmitTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => StaleEmit();

  // The context in parentheses is the context. Task 45 of the tracker.
  Future<void> test_context_in_parentheses() => assertAt(
    '''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = (ctx).state;
    await (ctx).join(() => send(post));
    (ctx).emit(feed.confirm(post));
  });
}
''',
    ['(ctx).emit(feed.confirm(post))'],
  );

  Future<void> test_copy_read_before_the_wait() {
    const code =
        '''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send(post));
    ctx.emit(feed.confirm(post));
  });
}
''';
    const span = 'ctx.emit(feed.confirm(post))';
    return assertDiagnostics(code, [
      lint(
        code.indexOf(span),
        span.length,
        messageContainsAll: ["'feed' was read from the state before"],
      ),
    ]);
  }

  // A body kept under a local name and given to a lane, from a parameter
  // too, runs in a SoloLanes as one given there in place does; a body that
  // gives itself to its own child is read once. Task 23 of the tracker,
  // round 2 of its review.
  Future<void> test_named_body_given_to_a_lane() => assertAt(
    '''
$_feed
  Job<void> like(SoloLane<Feed> dest, String post) {
    Future<void> step(SoloContext<Feed, Feed> ctx) async {
      final feed = ctx.state;
      await ctx.join(() => send(post));
      ctx.emit(feed.confirm(post));
    }

    return dest.enqueue<Feed, void>(step);
  }

  Job<void> walk(int depth) {
    Future<void> walk(SoloContext<Feed, Feed> ctx) async {
      if (depth-- > 0) await ctx.run(ctx.child<void>(walk));
      ctx.emit(ctx.state.settled);
    }

    return _likes.enqueue<Feed, void>(walk);
  }

  Job<void> wrapped(SoloLane<Feed> dest, String post) {
    final step = (SoloContext<Feed, Feed> ctx) async {
      final feed = ctx.state;
      await ctx.join(() => send(post));
      ctx.emit(feed.confirm(post));
    };

    return dest.enqueue<Feed, void>((step));
  }
}
''',
    ['ctx.emit(feed.confirm(post))', 'ctx.emit(feed.confirm(post))'],
  );

  // Two local bodies that start each other as children, each giving the
  // same method to a child, run in a lane when one of them is queued there,
  // and so does the method, whichever body is declared first. Task 31 of the
  // tracker.
  Future<void> test_bodies_that_start_each_other() => assertAt(
    '''
$_feed
  Future<void> step(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('step'));
    c.emit(kept.settled);
  }

  Future<void> other(SoloContext<Feed, Feed> c) async {
    final held = c.state;
    await c.join(() => send('other'));
    c.emit(held.settled);
  }

  Job<void> pingFirst(int depth) {
    late final Future<void> Function(SoloContext<Feed, Feed>) pong;
    Future<void> ping(SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(step));
      if (depth-- > 0) await ctx.run(ctx.child<void>(pong));
    }

    pong = (SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(step));
      if (depth-- > 0) await ctx.run(ctx.child<void>(ping));
    };
    return _likes.enqueue<Feed, void>(ping);
  }

  Job<void> pongFirst(int depth) {
    late final Future<void> Function(SoloContext<Feed, Feed>) ping;
    final pong = (SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(other));
      if (depth-- > 0) await ctx.run(ctx.child<void>(ping));
    };
    ping = (SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(other));
      if (depth-- > 0) await ctx.run(ctx.child<void>(pong));
    };
    return _likes.enqueue<Feed, void>(ping);
  }
}
''',
    ['c.emit(kept.settled)', 'c.emit(held.settled)'],
  );

  // A body the queue around takes for its own though no argument list holds
  // it right there, a literal in parentheses or a generic one instantiated,
  // runs in a lane all the same. Task 31 of the tracker, round 1 of its
  // review.
  Future<void> test_body_queued_in_parentheses() => assertAt(
    '''
$_feed
  Job<void> wrapped() => _likes.enqueue<Feed, void>(((ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send('wrapped'));
    ctx.emit(feed.settled);
  }));

  Job<void> generic() => _likes.enqueue<Feed, void>(
    (<T>(SoloContext<Feed, Feed> c) async {
      final kept = c.state;
      await c.join(() => send('generic'));
      c.emit(kept.settled);
    })<int>,
  );
}
''',
    ['ctx.emit(feed.settled)', 'c.emit(kept.settled)'],
  );

  // Bodies that start each other as children with no place in a lane from
  // outside stay out of lanes, and so does a method only they give: here the
  // ring is handed to a method of the user's own. Task 31 of the tracker.
  Future<void> test_ring_of_bodies_with_no_way_in() => assertAt('''
$_feed
  Future<void> step(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('step'));
    c.emit(kept.settled);
  }

  Job<void> ring(int depth) {
    late final Future<void> Function(SoloContext<Feed, Feed>) pong;
    Future<void> ping(SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(step));
      if (depth-- > 0) await ctx.run(ctx.child<void>(pong));
    }

    pong = (SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(step));
      if (depth-- > 0) await ctx.run(ctx.child<void>(ping));
    };
    return _start(ping);
  }

  Job<void> _start(Future<void> Function(SoloContext<Feed, Feed>) body) =>
      _reload.enqueue<Feed, void>((ctx) async {});
}
''', []);

  // Many bodies that start each other as children cost the rule a number of
  // steps that grows with their count, not with the paths between them.
  // Task 31 of the tracker.
  Future<void> test_many_bodies_that_start_each_other() {
    const count = 40;
    final names = [for (var i = 0; i < count; i++) 'f$i'];
    final code = StringBuffer('''
$_feed
  Future<void> step(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('step'));
    c.emit(kept.settled);
  }

  Job<void> chain(int depth) {
''');
    for (final name in names) {
      code.writeln(
        '    late final Future<void> Function(SoloContext<Feed, Feed>) $name;',
      );
    }
    for (var i = 0; i < count; i++) {
      final a = names[(i + 1) % count];
      final b = names[(i + 2) % count];
      code.writeln('''
    ${names[i]} = (SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(step));
      if (depth-- > 0) await ctx.run(ctx.child<void>($a));
      if (depth-- > 0) await ctx.run(ctx.child<void>($b));
    };''');
    }
    code.write('''
    return _likes.enqueue<Feed, void>(f0);
  }
}
''');
    return assertAt(code.toString(), ['c.emit(kept.settled)']);
  }

  // A child of a body that runs in a lane runs there too: a literal child
  // of a body given under its local name, a method or a local function given
  // to `child`, and a handler given to `each`. Task 23 of the tracker, round
  // 5 of its review.
  Future<void> test_children_of_a_body_in_a_lane() => assertAt(
    '''
$_feed
  Job<void> named(String post) {
    Future<void> body(SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>((c) async {
        final old = c.state;
        await c.join(() => send(post));
        c.emit(old.confirm(post));
      }));
    }

    return _likes.enqueue<Feed, void>(body);
  }

  Future<void> step(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('step'));
    c.emit(kept.settled);
  }

  Job<void> method() => _likes.enqueue<Feed, void>((ctx) async {
    await ctx.run(ctx.child<void>(step));
  });

  Job<void> local() => _likes.enqueue<Feed, void>((ctx) async {
    Future<void> inner(SoloContext<Feed, Feed> c) async {
      final copy = c.state;
      await c.join(() => send('inner'));
      c.emit(copy.settled);
    }

    await ctx.run(ctx.child<void>(inner));
  });

  Job<void> heard(Stream<String> s) => _likes.enqueue<Feed, void>((ctx) async {
    await ctx.each<String>(s, (c, post) async {
      final seen = c.state;
      await c.join(() => send(post));
      c.emit(seen.confirm(post));
    }).value;
  });
}
''',
    [
      'c.emit(old.confirm(post))',
      'c.emit(kept.settled)',
      'c.emit(copy.settled)',
      'c.emit(seen.confirm(post))',
    ],
  );

  // A method given to `child` or `each` of a body kept under its local name
  // runs in the lane the name is given to, and so does a generic one. Task
  // 23 of the tracker, round 6 of its review.
  Future<void> test_method_children_of_a_named_body_in_a_lane() => assertAt(
    '''
$_feed
  Future<void> step(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('step'));
    c.emit(kept.settled);
  }

  Future<void> onPost(SoloContext<Feed, Feed> c, String post) async {
    final seen = c.state;
    await c.join(() => send(post));
    c.emit(seen.confirm(post));
  }

  Job<void> named(Stream<String> s) {
    Future<void> body(SoloContext<Feed, Feed> ctx) async {
      await ctx.run(ctx.child<void>(step));
      await ctx.each<String>(s, onPost).value;
    }

    return _likes.enqueue<Feed, void>(body);
  }

  Future<void> generic<T>(SoloContext<Feed, Feed> c) async {
    final old = c.state;
    await c.join(() => send('generic'));
    c.emit(old.settled);
  }

  Job<void> typed() => _likes.enqueue<Feed, void>((ctx) async {
    await ctx.run(ctx.child<void>(generic<int>));
  });
}
''',
    [
      'c.emit(kept.settled)',
      'c.emit(seen.confirm(post))',
      'c.emit(old.settled)',
    ],
  );

  // A method runs in a lane by its name only where every place gives it to
  // a lane or to a child of a body in one: given to a child of a body queued
  // nowhere too, held by a variable or given nowhere, it is left alone. Task
  // 23 of the tracker, round 6 of its review.
  Future<void> test_method_given_elsewhere_too() => assertAt('''
$_feed
  Future<void> twice(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('twice'));
    c.emit(kept.settled);
  }

  Future<void> held(SoloContext<Feed, Feed> c) async {
    final copy = c.state;
    await c.join(() => send('held'));
    c.emit(copy.settled);
  }

  Job<void> here() => _likes.enqueue<Feed, void>((ctx) async {
    await ctx.run(ctx.child<void>(twice));
  });

  Future<void> Function(SoloContext<Feed, Feed>) loose() => (ctx) async {
    await ctx.run(ctx.child<void>(twice));
  };

  Job<void> kept() {
    final step = held;
    return _likes.enqueue<Feed, void>(held);
  }

  Future<void> unused(SoloContext<Feed, Feed> c) async {
    final old = c.state;
    await c.join(() => send('unused'));
    c.emit(old.settled);
  }
}
''', []);

  // A method torn off another object or given by `super` is not followed,
  // as decisions 117 and 197 say. Task 23 of the tracker, round 7 of its
  // review.
  Future<void> test_method_of_another_object_or_super() => assertAt('''
$_state
base class Base extends SoloLanes<Feed> {
  Base() : super(const Feed());

  Future<void> step(SoloContext<Feed, Feed> c) async {
    final kept = c.state;
    await c.join(() => send('step'));
    c.emit(kept.settled);
  }
}

final class Likes extends Base {
  Likes() {
    _likes = lane('likes');
  }

  late final SoloLane<Feed> _likes;

  @override
  Future<void> step(SoloContext<Feed, Feed> c) async {}

  Job<void> inherited() => _likes.enqueue<Feed, void>(super.step);
}

final class Desk extends SoloLanes<Feed> {
  Desk() : super(const Feed()) {
    _a = lane('a');
  }

  late final SoloLane<Feed> _a;

  Future<void> write(SoloContext<Feed, Feed> c) async {
    final copy = c.state;
    await c.join(() => send('write'));
    c.emit(copy.settled);
  }

  Job<void> theirs(Desk other) => _a.enqueue<Feed, void>(other.write);
}
''', []);

  // A body assigned in a nested function and given to a lane where the
  // variable is declared. Task 23 of the tracker, round 3 of its review.
  Future<void> test_body_assigned_in_a_nested_function() => assertAt(
    '''
$_feed
  Job<void> prepared(SoloLane<Feed> dest, String post) {
    late final Future<void> Function(SoloContext<Feed, Feed>) step;
    void prepare() {
      step = (ctx) async {
        final feed = ctx.state;
        await ctx.join(() => send(post));
        ctx.emit(feed.confirm(post));
      };
    }

    prepare();
    return dest.enqueue<Feed, void>(step);
  }
}
''',
    ['ctx.emit(feed.confirm(post))'],
  );

  // The first attempt of "A write that keeps the other lane's work" on the
  // lanes page of solo: the write before the wait keeps the copy fresh.
  Future<void> test_lanes_page_first_attempt() => assertAt(
    '''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    ctx.emit(feed.confirm('first'));
    await ctx.join(() => send(post));
    ctx.emit(feed.confirm('second'));
  });
}
''',
    ["ctx.emit(feed.confirm('second'))"],
  );

  // A body written as a method and given by its name to a lane.
  // A static method given by the name of its class.
  Future<void> test_static_method_body() => assertAt(
    '''
$_feed
  static Future<void> _settle(SoloContext<Feed, Feed> ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send('a'));
    ctx.emit(feed.settled);
  }

  Job<void> settle() => _likes.enqueue<Feed, void>(Likes._settle);
}
''',
    ['ctx.emit(feed.settled)'],
  );

  // A static method of a `SoloLanes` queued on a plain `Solo` runs there.
  Future<void> test_static_method_of_another_class() => assertAt('''
import 'package:solo/solo.dart';

class Parallel extends SoloLanes<int> {
  Parallel() : super(0);

  static Future<void> update(SoloContext<int, int> ctx) async {
    final saved = ctx.state;
    await ctx.pause(Duration.zero);
    ctx.emit(saved);
  }
}

class Serial extends Solo<int> {
  Serial() : super(0);

  Job<void> run() => enqueue<int, void>(Parallel.update);
}
''', []);

  // A method queued in two lanes writes over what the other lane wrote in
  // either of them.
  Future<void> test_method_body_in_two_lanes() => assertAt(
    '''
$_feed
  Future<void> _settle(SoloContext<Feed, Feed> ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send('a'));
    ctx.emit(feed.settled);
  }

  Job<void> settle(bool now) => now
      ? _reload.enqueue<Feed, void>(_settle)
      : _likes.enqueue<Feed, void>(_settle);
}
''',
    ['ctx.emit(feed.settled)'],
  );

  Future<void> test_method_body() => assertAt(
    '''
$_feed
  Future<void> _like(SoloContext<Feed, Feed> ctx, String post) async {
    final feed = ctx.state;
    await ctx.join(() => send(post));
    ctx.emit(feed.confirm(post));
  }

  Job<void> like(String post) =>
      _likes.enqueue<Feed, void>((ctx) => _like(ctx, post));

  Future<void> _settle(SoloContext<Feed, Feed> ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send('a'));
    ctx.emit(feed.settled);
  }

  Job<void> settle() => _likes.enqueue<Feed, void>(_settle);
}
''',
    ['ctx.emit(feed.settled)'],
  );

  Future<void> test_read_at_the_write() => assertAt('''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    ctx.emit(ctx.state.confirm(post));
    await ctx.join(() => send(post));
    ctx.emit(ctx.state.confirm(post));
  });
}
''', []);

  Future<void> test_read_after_the_last_wait() => assertAt('''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    await ctx.join(() => send(post));
    final feed = ctx.state;
    ctx.emit(feed.confirm(post));
  });
}
''', []);

  // A Solo has no other lane: only a child or externalSetState writes while
  // its job waits.
  Future<void> test_solo() => assertAt('''
$_state
final class Desk extends Solo<Feed> {
  Desk() : super(const Feed());

  Job<void> like(String post) => enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send(post));
    ctx.emit(feed.confirm(post));
  });
}
''', []);

  // The answer of the server written whole loses the other lane's writes
  // too, and the rule does not see it: nothing in it was read from the
  // state.
  Future<void> test_answer_of_the_server() => assertAt('''
$_feed
  Job<void> reload() => _reload.enqueue<Feed, void>((ctx) async {
    ctx.emit(await ctx.abandonable(fetchFeed));
  });
}
''', []);

  // The message names the variable the read went to, not the one written
  // after the wait.
  Future<void> test_value_built_on_the_copy() => _assertMessage(
    '''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send(post));
    final next = feed.confirm(post);
    ctx.emit((next.previous!.settled)..confirm(post));
  });
}
''',
    'ctx.emit((next.previous!.settled)..confirm(post))',
    "'feed' was read from the state before an 'await'",
  );

  Future<void> test_variable_read_again() => assertAt('''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    var feed = ctx.state;
    await ctx.join(() => send(post));
    feed = ctx.state;
    ctx.emit(feed.confirm(post));
  });
}
''', []);

  // The receiver is read before the argument is waited for.
  Future<void> test_wait_inside_the_write() => _assertMessage(
    '''
$_feed
  Job<void> reload() => _reload.enqueue<Feed, void>((ctx) async {
    ctx.emit(ctx.state.withPosts(await ctx.abandonable(fetchPosts)));
    ctx.emit(ctx.state.withPosts(const []));
  });
}
''',
    'ctx.emit(ctx.state.withPosts(await ctx.abandonable(fetchPosts)))',
    "'ctx.state' is read before the 'await' inside this 'emit'",
  );

  // The action of join runs at once, and the body suspends after it: a write
  // in the action comes before the wait.
  Future<void> test_write_in_the_action_of_a_wait() => assertAt('''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.join(() async {
      ctx.emit(feed.confirm(post));
      await send(post);
    });
  });
}
''', []);

  Future<void> test_conditional_wait() => assertAt(
    '''
$_feed
  Job<void> like(String post, {required bool remote}) =>
      _likes.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        if (remote) await ctx.join(() => send(post));
        ctx.emit(feed.confirm(post));
      });
}
''',
    ['ctx.emit(feed.confirm(post))'],
  );

  // Each branch of ?:, ?? and a switch expression is a value the write may
  // be built on.
  Future<void> test_branches() => assertAt(
    '''
$_feed
  Job<void> like(String post, {required bool liked, Feed? next}) =>
      _likes.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        await ctx.join(() => send(post));
        ctx.emit(liked ? feed.confirm(post) : feed);
        ctx.emit(next ?? feed);
        ctx.emit(switch (liked) { true => ctx.state, false => feed.settled });
        ctx.emit(liked ? ctx.state.confirm(post) : (next ?? ctx.state));
      });
}
''',
    [
      'ctx.emit(liked ? feed.confirm(post) : feed)',
      'ctx.emit(next ?? feed)',
      'ctx.emit(switch (liked) { true => ctx.state, false => feed.settled })',
    ],
  );

  // A write that rebuilds the copy from itself after the wait is no fresh
  // read.
  Future<void> test_self_assignment_conditional() => assertAt(
    '''
$_feed
  Job<void> like(String post, bool liked) =>
      _likes.enqueue<Feed, void>((ctx) async {
        var feed = ctx.state;
        await ctx.join(() => send(post));
        feed = liked ? feed.confirm(post) : feed;
        ctx.emit(feed);
      });
}
''',
    ['ctx.emit(feed)'],
  );

  Future<void> test_self_assignment_coalesce() => assertAt(
    '''
$_feed
  Job<void> like(String post, Feed? next) =>
      _likes.enqueue<Feed, void>((ctx) async {
        var feed = ctx.state;
        await ctx.join(() => send(post));
        feed = next ?? feed;
        ctx.emit(feed);
      });
}
''',
    ['ctx.emit(feed)'],
  );

  Future<void> test_self_assignment_switch() => assertAt(
    '''
$_feed
  Job<void> like(String post, bool liked) =>
      _likes.enqueue<Feed, void>((ctx) async {
        var feed = ctx.state;
        await ctx.join(() => send(post));
        feed = switch (liked) {
          true => feed.confirm(post),
          false => feed,
        };
        ctx.emit(feed);
      });
}
''',
    ['ctx.emit(feed)'],
  );

  // A function declared in the body that nothing calls does not refresh the
  // copy.
  Future<void> test_function_declared_in_the_body_refreshes_nothing() =>
      assertAt(
        '''
$_feed
  Job<void> like(String post) =>
      _likes.enqueue<Feed, void>((ctx) async {
        var feed = ctx.state;
        await ctx.join(() => send(post));
        void refresh() {
          feed = ctx.state;
        }
        ctx.emit(feed.confirm(post));
      });
}
''',
        ['ctx.emit(feed.confirm(post))'],
      );

  Future<void> test_function_expression_refreshes_nothing() => assertAt(
    '''
$_feed
  Job<void> like(String post) =>
      _likes.enqueue<Feed, void>((ctx) async {
        var feed = ctx.state;
        await ctx.join(() => send(post));
        final refresh = () {
          feed = ctx.state;
        };
        ctx.emit(feed.confirm(post));
        refresh;
      });
}
''',
    ['ctx.emit(feed.confirm(post))'],
  );

  // A branch that ends the job waits for no write after it.
  Future<void> test_branch_that_returns() => assertAt('''
$_feed
  Job<void> like(String post, bool empty) =>
      _likes.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        if (empty) {
          await ctx.join(() => send(post));
          return;
        }
        ctx.emit(feed.confirm(post));
      });
}
''', []);

  Future<void> test_branch_that_throws() => assertAt('''
$_feed
  Job<void> like(String post, bool empty) =>
      _likes.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        if (empty) {
          await ctx.join(() => send(post));
          throw post;
        }
        ctx.emit(feed.confirm(post));
      });
}
''', []);

  // The same branch without the end: its wait is before the write.
  Future<void> test_branch_that_falls_through() => assertAt(
    '''
$_feed
  Job<void> like(String post, bool empty) =>
      _likes.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        if (empty) {
          await ctx.join(() => send(post));
        }
        ctx.emit(feed.confirm(post));
      });
}
''',
    ['ctx.emit(feed.confirm(post))'],
  );

  // A write inside that branch, after its wait, is still stale.
  Future<void> test_write_in_the_branch_that_returns() => assertAt(
    '''
$_feed
  Job<void> like(String post, bool empty) =>
      _likes.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        if (empty) {
          await ctx.join(() => send(post));
          ctx.emit(feed.confirm(post));
          return;
        }
      });
}
''',
    ['ctx.emit(feed.confirm(post))'],
  );

  Future<void> test_state_as_and_await_for() => assertAt(
    '''
$_feed
  Job<void> likeAll() => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.stateAs<Feed>();
    await for (final post in posts()) {
      ctx.emit(feed.confirm(post));
    }
  });
}
''',
    ['ctx.emit(feed.confirm(post))'],
  );

  // A function the body does not wait for suspends nothing of the body.
  Future<void> test_wait_in_unattended_work() => assertAt('''
$_feed
  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    ctx.unattended(() async {
      await send(post);
    });
    ctx.emit(feed.confirm(post));
  });
}
''', []);

  // A child, a body given to job and a body given to a lane the code does
  // not declare run in a lane too: whichever lane it is, it has neighbours.
  Future<void> test_child_job_and_mixin() => assertAt(
    '''
$_feed
  SoloJob<void> confirm(String post) => _likes.job<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.run(ctx.child((child) async {
      final copy = child.state;
      final parents = ctx.state;
      await child.join(() => send(post));
      child.emit(copy.confirm(post));
      child.emit(parents.confirm(post));
    }));
    ctx.emit(feed.confirm(post));
  });
}

mixin Steps on SoloLanes<Feed> {
  Job<void> step(SoloLane<Feed> lane, String post) =>
      lane.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        await ctx.join(() => send(post));
        ctx.emit(feed.confirm(post));
      });
}
''',
    [
      'child.emit(copy.confirm(post))',
      'child.emit(parents.confirm(post))',
      'ctx.emit(feed.confirm(post))',
      'ctx.emit(feed.confirm(post))',
    ],
  );

  // A body given to a pool runs in a SoloLanes as one given to a lane does,
  // a pool the code does not declare included: the other jobs of the pool
  // and the lanes write while it waits.
  Future<void> test_pool_member_body() => assertAt(
    '''
$_state
final class Likes extends SoloLanes<Feed> {
  Likes() : super(const Feed()) {
    _likes = pool('likes', concurrency: 4);
  }

  late final SoloPool<Feed> _likes;

  Job<void> like(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send(post));
    ctx.emit(feed.confirm(post));
  });
}

mixin Steps on SoloLanes<Feed> {
  Job<void> step(SoloPool<Feed> places, String post) =>
      places.enqueue<Feed, void>((ctx) async {
        final feed = ctx.state;
        await ctx.join(() => send(post));
        ctx.emit(feed.confirm(post));
      });
}
''',
    ['ctx.emit(feed.confirm(post))', 'ctx.emit(feed.confirm(post))'],
  );

  // A body handed to a Solo runs in the Solo. A value read in the body of a
  // parent is not followed into the body of its child: the rule looks at
  // one body.
  Future<void> test_solo_and_another_context() => assertAt('''
$_feed
  late final Desk desk;

  Job<void> relay(String post) => desk.hand((ctx) async {
    final feed = ctx.state;
    await ctx.join(() => send(post));
    ctx.emit(feed.confirm(post));
  });

  Job<void> nested(String post) => _likes.enqueue<Feed, void>((ctx) async {
    final feed = ctx.state;
    await ctx.run(ctx.child((child) async {
      child.emit(feed.confirm(post));
    }));
  });
}

final class Desk extends Solo<Feed> {
  Desk() : super(const Feed());

  Job<void> hand(Future<void> Function(SoloContext<Feed, Feed> ctx) body) =>
      enqueue(body);
}
''', []);

  // A child of a job of another controller writes the state of that
  // controller, which has no other lane.
  Future<void> test_child_of_another_controller() => assertAt('''
$_feed
  late final Desk desk;

  Job<void> relay(String post) => desk.hand((outer) async {
    await outer.run(outer.child((child) async {
      final copy = child.state;
      await child.join(() => send(post));
      child.emit(copy.confirm(post));
    }));
  });
}

final class Desk extends Solo<Feed> {
  Desk() : super(const Feed());

  Job<void> hand(Future<void> Function(SoloContext<Feed, Feed> ctx) body) =>
      enqueue(body);
}
''', []);

  // A record state rebuilt field by field: a field passed on from the copy
  // read before the wait writes back what that copy held.
  Future<void> test_record_field_from_the_copy() => _assertMessage(
    '''
$_counts
  Job<void> tap() => _taps.enqueue<Counts, void>((ctx) async {
    final saved = ctx.state;
    await ctx.join(() => send('tap'));
    ctx.emit((taps: saved.taps + 1, loads: saved.loads));
  });
}
''',
    'ctx.emit((taps: saved.taps + 1, loads: saved.loads))',
    "'saved' was read from the state before an 'await'",
  );

  Future<void> test_record_fields() => assertAt(
    r'''
import 'package:solo/solo.dart';

Future<void> send(String what) async {}

final class Pair extends SoloLanes<(int, ({int taps, int loads}))> {
  Pair() : super((0, (taps: 0, loads: 0))) {
    _left = lane('left');
  }

  late final SoloLane<(int, ({int taps, int loads}))> _left;

  Job<void> positional() =>
      _left.enqueue<(int, ({int taps, int loads})), void>((ctx) async {
        final saved = ctx.state;
        await ctx.join(() => send('tap'));
        ctx.emit((1, saved.$2));
      });

  Job<void> nested() =>
      _left.enqueue<(int, ({int taps, int loads})), void>((ctx) async {
        final saved = ctx.state;
        await ctx.join(() => send('tap'));
        ctx.emit((2, (taps: 1, loads: saved.$2.loads)));
      });
}
''',
    [
      r'ctx.emit((1, saved.$2))',
      r'ctx.emit((2, (taps: 1, loads: saved.$2.loads)))',
    ],
  );

  // A field read at the write, or computed from the copy rather than passed
  // on, is not reported: the rule follows what a field holds, not what it is
  // computed from.
  Future<void> test_record_fields_read_at_the_write() => assertAt('''
$_counts
  Job<void> tap() => _taps.enqueue<Counts, void>((ctx) async {
    final saved = ctx.state;
    await ctx.join(() => send('tap'));
    ctx.emit((taps: saved.taps + 1, loads: ctx.state.loads));
  });
}
''', []);

  /// Asserts one diagnostic at [span] of [code] whose message has [message].
  Future<void> _assertMessage(String code, String span, String message) =>
      assertDiagnostics(code, [
        lint(code.indexOf(span), span.length, messageContainsAll: [message]),
      ]);
}

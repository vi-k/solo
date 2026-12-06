----------------------------- MODULE SoloQueue -----------------------------
(* The queue of solo 2.1 by its code: a lane and a pool of SoloLanes, the
   four policies, the window of the start rules, the pump, cancelAll, close
   and the drain, and the accumulators: their groups, the three policies of
   an event and the timing that keeps a group waiting for its window. The
   caller's code the pass runs may call the API between any two moves of
   the pass, the line of Solo.debug at the end of an empty step included.
   A call that ends jobs runs foreign code between its own moves too: a
   frame of the kinds FRAMES names splits it into moves with any call
   between two of them, made whole, by the rules of what the frame took.
   No bodies: a running job ends when TLC lets it, and a write of the state
   may cancel it by its keepWhile at any moment. No time: a timer fires
   when TLC lets it.                                                       *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS JOBS, KEYS, NOKEY, SETUP, PCAP, POLS, ACCS, ATIMES, APOLS, ACNS,
          MERGES, MUT, FRAMES, WINDOWS

\* The kinds of frames: a replacement, cancelAll, a close that cancels, the
\* cancel() of a queued job and a refused enqueue or add.
Kinds == {"keep", "all", "close", "remove", "refuse"}
ASSUME FRAMES \subseteq Kinds
ASSUME WINDOWS \in BOOLEAN
\* The windows of a call made whole are kept only for the calls that are
\* whole in the code too: the check of a log runs every kind of frame.
ASSUME WINDOWS => FRAMES = Kinds

\* The cores in the order of declaration, as the pump walks them.
Order == CASE SETUP = "pool" -> <<"P">>
           [] SETUP = "lane" -> <<"L">>
           [] OTHER -> <<"L", "P">>
Cores == {Order[i] : i \in 1..Len(Order)}
IsPool(c) == c = "P"
Cap(c) == IF IsPool(c) THEN PCAP ELSE 1
CoreIdx(c) == CHOOSE i \in 1..Len(Order) : Order[i] = c

VARIABLES
  st,      \* "new", "queued", "window" (rules asked), "running", "out"
           \* (taken out of the queue by a call, its end to come), "done"
  co,      \* the core the job was enqueued in, "none" before
  ky,      \* its key, NOKEY for none
  pl,      \* its policy: "seq", "drop", "keep", "restart"
  cn,      \* cancellable
  pos,     \* its place in the queue of its core
  lo, hi,  \* the places last given to `first: true` and to the tail
  mk,      \* a cancellation the running job took: "no", "request", "rule"
  out,     \* outcome: "none", "done", "cancelled"
  rs,      \* reason of the cancellation
  ac,      \* the accumulator the job is a group of, "none" for a plain job
  af,      \* every accumulator: its core, key, timing, policy, cancellable
  open,    \* the group takes events
  deb,     \* its debounce timer: 0 none, 1 counting from its last event,
           \* 2 counting from an earlier one
  thr,     \* the interval timer of the accumulator runs
  ev,      \* the events joined to groups, counted only when MERGES > 0
  cl,      \* "open", "draining", "cancelling", "closed"; "closing" (closed,
           \* not yet draining) only under MUT = "drainFlagAfterLine"
  due,     \* a pump is scheduled
  pass,    \* the cores the running pass has yet to step, the head in its step
  drained, \* cores this pass found drained
  lch,     \* the step of the head core launched a job
  win,     \* the job whose start rules are asked, or "none"
  said,    \* the step of the head core took nothing and says so to the
           \* caller's Solo.debug
  kob,     \* ghost: a job of a pool was taken while one of its key queued
           \* before it
  fob,     \* ghost: a job was taken while a ready one queued before it
  stopped, \* ghost: a close that cancels came
  ths,     \* ghost: the interval the last start of a group began is not over
  seb,     \* ghost: an event joined a sealed group
  atb,     \* ghost: an event of `adjacent` joined a group off the tail
  tsb,     \* ghost: a throttle group started in the interval of the last one
  dwb,     \* ghost: a debounce group went out before a pause after its last
           \* event
  old,     \* ghost: the cancellable jobs of its key a keepLatest or restart
           \* call found queued or in the window of the rules; not in View
  nw,      \* ghost: the jobs queued from a window of the call under way; in
           \* View, since nob reads it
  cdb,     \* ghost: a drop of a close left a job in a queue
  nob,     \* ghost: a move of a call ended or asked a job queued from one of
           \* its windows
  rqb,     \* ghost: a restart left a cancellable running job of its key
           \* neither asked nor holding the request
  rfb,     \* ghost: a restart move asked the running job for a new job that
           \* is over
  frk,     \* the kind of the call under way with moves left, or "none";
           \* "drain" only under MUT = "drainFlagAfterLine"
  todo,    \* the moves left to it, in the order of the code
  own,     \* the jobs it took: no other call ends them
  dq,      \* of every job, the first request another call made of it while
           \* it was taken: "none" or the reason it gives
  cond,    \* of every accumulator, its group that is first if the call
           \* removes the taken groups queued before it, or "none"
  wq       \* the windows of foreign code the last step gave, in order; kept
           \* only when WINDOWS

vars == <<st, co, ky, pl, cn, pos, lo, hi, mk, out, rs, ac, af, open, deb,
          thr, ev, cl, due, pass, drained, lch, win, said, kob, fob, stopped,
          ths, seb, atb, tsb, dwb, old, nw, cdb, nob, rqb, rfb, frk, todo,
          own, dq, cond, wq>>

\* What no job action touches.
pump == <<cl, pass, drained, lch, win, said, kob, fob, stopped>>
jobFix == <<co, ky, pl, cn, pos, lo, hi>>
\* What only an event of an accumulator touches.
grpFix == <<ac, af, ev, seb, atb>>
\* The timers of the accumulators with the ghosts they feed.
tim == <<thr, ths, tsb, dwb>>
\* What only a call with moves, or one made within it, touches.
frame == <<frk, todo, own, dq, cond>>
\* The ghosts of the properties of a call.
gh == <<old, nw, cdb, nob, rqb, rfb>>

-----------------------------------------------------------------------------
Live(j) == st[j] \in {"queued", "window", "running"}
GoingOn(j) == Live(j) /\ mk[j] = "no"
Queued(c) == {j \in JOBS : st[j] = "queued" /\ co[j] = c}
Running(c) == {j \in JOBS : st[j] = "running" /\ co[j] = c}
Busy(c) == {j \in JOBS : st[j] \in {"window", "running"} /\ co[j] = c}
Draining == cl = "draining"
\* What the call under way took the searches of a call made in its windows
\* do not see; MUT = "claimVisible" shows it to them.
Hid == IF MUT = "claimVisible" THEN {} ELSE own
\* The pool knows it is in its step until the step returns, but no longer
\* while the step says its line; MUT = "lineKeepsStepping" is the code before
\* that fix, where the pool knew it was in its step then too.
InStep(c) == /\ pass # <<>> /\ Head(pass) = c
             /\ (MUT = "lineKeepsStepping" \/ ~said)

\* A key is held by the job of the pool that runs with it or whose rules are
\* asked; a cancelled one that winds down holds it still.
Held(c, k) ==
  \E h \in JOBS : /\ co[h] = c /\ ky[h] = k /\ st[h] \in {"window", "running"}
                  /\ (MUT = "cancelledFreesKey" => mk[h] = "no")

Full(c) ==
  CASE MUT = "poolOverfill" /\ IsPool(c) -> Cardinality(Running(c)) > Cap(c)
    [] MUT = "laneTwo" /\ ~IsPool(c) -> FALSE
    [] OTHER -> Cardinality(Running(c)) >= Cap(c)

\* The head of its key: no job of the key is queued before it.
KeyHead(c, j) ==
  \A y \in Queued(c) : (y # j /\ ky[y] = ky[j]) =>
    IF MUT = "keyStack" THEN pos[y] < pos[j] ELSE pos[y] > pos[j]

\* A group is out of its window when its timing lets it go: at once without
\* one, after the pause of a debounce, outside the interval of a throttle.
GReady(j) ==
  \/ ac[j] = "none"
  \/ CASE af[ac[j]].time = "none" -> TRUE
       [] af[ac[j]].time = "debounce" ->
            deb[j] = 0 \/ MUT = "debounceIgnored"
       [] OTHER -> ~thr[ac[j]] \/ MUT = "throttleIgnored"

\* The candidates of a pool: the head of every free key and every job
\* without a key, a group waiting for its window among them.
Cand(c) ==
  {j \in Queued(c) :
     \/ ky[j] = NOKEY
     \/ KeyHead(c, j) /\ (MUT = "keyNotHeld" \/ ~Held(c, ky[j]))}

\* The jobs the pump may take next: in a lane the first job of the queue out
\* of its window, in a pool every candidate out of its window.
Ready(c) ==
  IF IsPool(c)
  THEN {j \in Cand(c) : GReady(j)}
  ELSE {j \in Queued(c) :
          GReady(j) /\ \A y \in Queued(c) : GReady(y) => pos[y] >= pos[j]}

\* The first of them in the queue.
Pick(c) ==
  IF MUT = "pickLast"
  THEN CHOOSE j \in Ready(c) : \A y \in Ready(c) : pos[j] >= pos[y]
  ELSE CHOOSE j \in Ready(c) : \A y \in Ready(c) : pos[j] <= pos[y]

\* A job that ends off the queue brings the pump back in a drain; so does the
\* removal or the move of a pool's candidate that has a job of its key behind
\* it, made outside the step of that pool.
WakeDrain(D) == D # {} /\ Draining /\ MUT # "noPumpOnDrainDrop"
UnlinkWakes(D) ==
  /\ MUT # "noPumpOnUnlink"
  /\ \E x \in D : /\ st[x] = "queued" /\ IsPool(co[x]) /\ ~InStep(co[x])
                  /\ x \in Cand(co[x]) /\ ky[x] # NOKEY
                  /\ \E y \in Queued(co[x]) : y # x /\ ky[y] = ky[x]

\* The groups of D let go of their events and of their debounce timers.
Released(D) ==
  /\ open' = [y \in JOBS |-> IF y \in D THEN FALSE ELSE open[y]]
  /\ deb' = [y \in JOBS |-> IF y \in D THEN 0 ELSE deb[y]]

\* Dropping a queued group leaves the interval of its accumulator running.
ThrAfterDropOf(t, D) ==
  [a \in ACCS |->
     IF /\ MUT = "dropStopsInterval"
        /\ \E y \in D : ac[y] = a /\ st[y] = "queued"
     THEN FALSE ELSE t[a]]
ThrAfterDrop(D) == ThrAfterDropOf(thr, D)

\* The group an event of `a` joins: for `adjacent` the job at the tail of the
\* queue if it is an open group of `a`, for the others the last open group of
\* `a` in the queue. With none the event makes a group of its own. A group a
\* call took is that call's to end: an event never joins it, and one at the
\* tail leaves `adjacent` no group to join.
Joinable(a, y) == ac[y] = a /\ (open[y] \/ MUT = "joinSealed") /\ y \notin Hid
Candidates(a) ==
  LET c == af[a].core IN
  IF af[a].pol = "adjacent" /\ MUT # "adjacentAsJoin"
  THEN {y \in Queued(c) :
          Joinable(a, y) /\ \A z \in Queued(c) : pos[z] <= pos[y]}
  ELSE {y \in Queued(c) :
          Joinable(a, y) /\ \A z \in Queued(c) : Joinable(a, z) =>
                                                   pos[z] <= pos[y]}

-----------------------------------------------------------------------------
\* The order the code walks jobs in: core by core, the job in the window of
\* the rules first, then the queue.
Before(x, y) ==
  \/ CoreIdx(co[x]) < CoreIdx(co[y])
  \/ /\ co[x] = co[y]
     /\ \/ st[x] = "window" /\ st[y] # "window"
        \/ (st[x] = "window") = (st[y] = "window") /\ pos[x] < pos[y]
\* S by Before, each job at its rank. Not recursive: TLC does not keep the
\* value of an argument, and a recursion that hands S \ {x} down computes
\* every level again for each use, exponentially in the size of S.
InOrder(S) ==
  LET Rank(x) == Cardinality({y \in S : Before(y, x)})
  IN [k \in 1..Cardinality(S) |-> CHOOSE x \in S : Rank(x) = k - 1]

\* A move of a frame, and a window of foreign code.
Mv(m, j, n) == [m |-> m, j |-> j, n |-> n]
Win(k, j) == [k |-> k, j |-> j]

RECURSIVE Each(_, _)
Each(m, s) == IF s = <<>> THEN <<>>
              ELSE <<Mv(m, Head(s), "none")>> \o Each(m, Tail(s))

\* The moves that remove the jobs of s for a call that took T: one it did
\* not take turns the removal down, one in the window of the rules ends at
\* once, a queued one leaves the queue and then ends.
RECURSIVE Moves(_, _)
Moves(s, T) ==
  IF s = <<>> THEN <<>>
  ELSE LET y == Head(s) IN
       (IF y \notin T THEN <<Mv("deny", y, "none")>>
        ELSE IF st[y] = "window" THEN <<Mv("fin", y, "none")>>
        ELSE <<Mv("out", y, "none"), Mv("fin", y, "none")>>)
       \o Moves(Tail(s), T)

\* The windows a call gives: a call made in the window of another call says
\* nothing to the check, which hears only the windows of the outer one.
Wq(s) == wq' = IF WINDOWS /\ frk = "none" THEN s ELSE <<>>
MoveWq(s) == wq' = IF WINDOWS THEN s ELSE <<>>

\* The reason the call under way gives the jobs it ends.
FrameWhy == CASE frk = "keep" -> "replaced"
              [] frk = "close" -> "closed"
              [] OTHER -> "manual"

\* A request made of a taken job waits for the call to let go of it.
Defer(D, r) == [y \in JOBS |-> IF y \in D /\ dq[y] = "none" THEN r ELSE dq[y]]
\* Let go of, a running job takes the request that waited for it.
Applies(y) == /\ y \in own /\ dq[y] # "none"
              /\ st[y] = "running" /\ mk[y] = "no"
AskOf(y) == IF dq[y] = "keep" THEN "rule" ELSE "request"

-----------------------------------------------------------------------------
Init ==
  /\ st = [j \in JOBS |-> "new"]
  /\ co = [j \in JOBS |-> "none"]
  /\ ky = [j \in JOBS |-> NOKEY]
  /\ pl = [j \in JOBS |-> "seq"]
  /\ cn = [j \in JOBS |-> TRUE]
  /\ pos = [j \in JOBS |-> 0]
  /\ lo = 0 /\ hi = 0
  /\ mk = [j \in JOBS |-> "no"]
  /\ out = [j \in JOBS |-> "none"]
  /\ rs = [j \in JOBS |-> "none"]
  /\ ac = [j \in JOBS |-> "none"]
  /\ af \in [ACCS -> [core : Cores, key : KEYS \cup {NOKEY}, time : ATIMES,
                      pol : APOLS, cn : ACNS]]
  /\ open = [j \in JOBS |-> FALSE]
  /\ deb = [j \in JOBS |-> 0]
  /\ thr = [a \in ACCS |-> FALSE]
  /\ ev = 0
  /\ cl = "open" /\ due = FALSE /\ pass = <<>> /\ drained = 0 /\ lch = FALSE
  /\ win = "none" /\ said = FALSE
  /\ kob = FALSE /\ fob = FALSE
  /\ stopped = FALSE
  /\ ths = [a \in ACCS |-> FALSE]
  /\ seb = FALSE /\ atb = FALSE /\ tsb = FALSE /\ dwb = FALSE
  /\ old = {} /\ nw = {}
  /\ cdb = FALSE /\ nob = FALSE /\ rqb = FALSE /\ rfb = FALSE
  /\ frk = "none" /\ todo = <<>> /\ own = {}
  /\ dq = [j \in JOBS |-> "none"]
  /\ cond = [a \in ACCS |-> "none"]
  /\ wq = <<>>

\* A refused enqueue: its end is decided, the line says so, then it ends.
\* Made whole, it ends at once.
Refused(j, why) ==
  IF frk = "none" /\ "refuse" \in FRAMES
  THEN /\ st' = [st EXCEPT ![j] = "out"]
       /\ rs' = [rs EXCEPT ![j] = why]
       /\ frk' = "refuse"
       /\ todo' = <<Mv("fin", j, "none")>>
       /\ MoveWq(<<Win("refused", j)>>)
       /\ UNCHANGED <<out, due, own, dq>>
  ELSE /\ st' = [st EXCEPT ![j] = "done"]
       /\ out' = [out EXCEPT ![j] = "cancelled"]
       /\ rs' = [rs EXCEPT ![j] = why]
       /\ due' = (due \/ WakeDrain({j}))
       /\ Wq(<<Win("refused", j), Win("fin", j)>>)
       /\ UNCHANGED <<frk, todo, own, dq>>

\* An accepted enqueue that removes nothing: its line is its last window.
Plain(j, np, f) ==
  /\ st' = [st EXCEPT ![j] = "queued"]
  /\ pos' = [pos EXCEPT ![j] = np]
  /\ lo' = IF f THEN np ELSE lo
  /\ hi' = IF f THEN hi ELSE np
  /\ due' = TRUE
  /\ Wq(<<Win("enqueue", j)>>)
  /\ UNCHANGED <<out, rs, mk, rqb, open, deb, thr, frk, todo, own, dq>>

\* keepLatest and restart: the jobs of the key queued or in the window of the
\* rules, the one in the window first, and for restart the running job of
\* the key. In a frame the call takes them before its line, and then
\* removes them one by one, a `cancellable: false` one turning it down; the
\* running one, taken if it may be cancelled, is asked last, if the new job
\* still lives. Made whole, the call removes and asks at once; a request
\* to a job another call took waits for that call. Either way the call marks
\* the cancellable jobs of its key it finds queued or in the window: they
\* are the ones it must end. MUT = "keepClearsAfterLine" collects its list
\* only after its line, from the queue as it is then.
Replace(j, c, k, p, np, f) ==
  LET w == {y \in JOBS : st[y] = "window" /\ co[y] = c /\ ky[y] = k}
      qd == {y \in Queued(c) : ky[y] = k}
      Lst == IF MUT = "keepSparesQueue" THEN {} ELSE (w \cup qd) \ Hid
      R == IF p = "restart" THEN {h \in Running(c) : ky[h] = k} ELSE {}
      late == MUT = "keepClearsAfterLine"
  IN
  /\ old' = old \cup {y \in w \cup qd : cn[y]}
  /\ IF frk = "none" /\ "keep" \in FRAMES
     THEN
       LET T == {h \in R : cn[h] /\ mk[h] = "no"}
                \cup (IF late THEN {} ELSE {y \in Lst : cn[y]})
           rst == IF R = {} THEN <<>>
                  ELSE <<Mv("restart", CHOOSE h \in R : TRUE, j)>>
           mv == IF late THEN <<Mv("collect", j, "none")>> \o rst
                 ELSE Moves(InOrder(Lst), T) \o rst
       IN IF mv = <<>>
          THEN Plain(j, np, f)
          ELSE /\ st' = [st EXCEPT ![j] = "queued"]
               /\ pos' = [pos EXCEPT ![j] = np]
               /\ lo' = IF f THEN np ELSE lo
               /\ hi' = IF f THEN hi ELSE np
               /\ frk' = "keep" /\ todo' = mv /\ own' = T
               /\ MoveWq(<<Win("enqueue", j)>>)
               /\ UNCHANGED <<out, rs, mk, due, rqb, open, deb, thr, dq>>
     ELSE
    LET Rm == {y \in Lst : cn[y]}
        Tg == IF p = "restart" /\ MUT # "restartNoCancel"
              THEN {h \in R : cn[h] /\ mk[h] = "no"} ELSE {}
        Now == Tg \ Hid
    IN /\ st' = [y \in JOBS |->
                   IF y = j THEN "queued"
                   ELSE IF y \in Rm THEN "done" ELSE st[y]]
       /\ pos' = [pos EXCEPT ![j] = np]
       /\ lo' = IF f THEN np ELSE lo
       /\ hi' = IF f THEN hi ELSE np
       /\ out' = [y \in JOBS |-> IF y \in Rm THEN "cancelled" ELSE out[y]]
       /\ rs' = [y \in JOBS |->
                   IF y \in Rm \cup Now THEN "replaced" ELSE rs[y]]
       /\ mk' = [y \in JOBS |-> IF y \in Now THEN "request" ELSE mk[y]]
       /\ dq' = Defer(Tg \cap Hid, "replaced")
       /\ due' = TRUE
       /\ Released(Rm)
       /\ thr' = ThrAfterDrop(Rm)
       /\ rqb' = (rqb \/ \E h \in R : /\ cn[h] /\ mk[h] = "no"
                                    /\ mk'[h] = "no" /\ dq'[h] = "none")
       \* Whole at the top only without frames, where no window is kept.
       /\ wq' = <<>>
       /\ UNCHANGED <<frk, todo, own>>

\* enqueueJob: refused when closed, a duplicate for `droppable`, otherwise
\* queued; `keepLatest` and `restart` remove the queued jobs of the key, the
\* one in the window included, but not a `cancellable: false` one; `restart`
\* asks the running job of the key to cancel. An event of an accumulator
\* after a close is such a refused job as well.
Enqueue(j) ==
  /\ st[j] = "new"
  /\ \E c \in Cores, k \in KEYS \cup {NOKEY}, p \in POLS, b \in BOOLEAN,
        f \in BOOLEAN :
       /\ p # "seq" => k # NOKEY
       /\ co' = [co EXCEPT ![j] = c]
       /\ ky' = [ky EXCEPT ![j] = k]
       /\ pl' = [pl EXCEPT ![j] = p]
       /\ cn' = [cn EXCEPT ![j] = b]
       /\ LET closed == cl # "open"
              twin(o) == /\ co[o] = c /\ ky[o] = k /\ GoingOn(o)
                         /\ o \notin Hid
                         /\ (MUT = "dupQueueOnly" => st[o] = "queued")
              dup == /\ ~closed \/ Draining
                     /\ p = "drop"
                     /\ \E o \in JOBS : twin(o)
              np == IF f THEN lo - 1 ELSE hi + 1
          IN IF closed \/ dup
             THEN /\ Refused(j, IF dup THEN "dup" ELSE "closedEnq")
                  /\ UNCHANGED <<pos, lo, hi, mk, old, nw, rqb, open, deb, thr>>
             ELSE /\ nw' = IF frk = "none" THEN nw ELSE nw \cup {j}
                  /\ IF p \in {"keep", "restart"}
                     THEN Replace(j, c, k, p, np, f)
                     ELSE Plain(j, np, f) /\ UNCHANGED old
  /\ UNCHANGED <<grpFix, cl, pass, drained, lch, win, said, kob, fob, stopped,
                 ths, tsb, dwb, cdb, nob, rfb, cond>>

\* add() of an accumulator with no group to join: a new group goes to the
\* tail as a sequential job of the accumulator's key; a debounce starts its
\* timer, and a throttle with `startAtOnce: false` starts the interval when
\* the accumulator has no group queued or running. If every group it has
\* queued is one a call took, the new one is first only if that call
\* removes them: the call starts the interval then.
AddNew(j, a) ==
  /\ st[j] = "new" /\ cl = "open"
  /\ Candidates(a) = {}
  /\ LET f == af[a]
         runs == \E y \in JOBS : ac[y] = a /\ st[y] = "running"
         qs == {y \in JOBS : ac[y] = a /\ st[y] = "queued"}
     IN
       /\ st' = [st EXCEPT ![j] = "queued"]
       /\ co' = [co EXCEPT ![j] = f.core]
       /\ ky' = [ky EXCEPT ![j] = f.key]
       /\ cn' = [cn EXCEPT ![j] = f.cn]
       /\ pos' = [pos EXCEPT ![j] = hi + 1]
       /\ hi' = hi + 1
       /\ ac' = [ac EXCEPT ![j] = a]
       /\ open' = [open EXCEPT ![j] = TRUE]
       /\ deb' = [deb EXCEPT ![j] = IF f.time = "debounce" THEN 1 ELSE 0]
       /\ thr' = IF f.time = "late" /\ ~runs /\ qs = {}
                 THEN [thr EXCEPT ![a] = TRUE] ELSE thr
       /\ cond' = IF f.time = "late" /\ ~runs /\ qs # {} /\ qs \subseteq own
                  THEN [cond EXCEPT ![a] = j] ELSE cond
  /\ due' = TRUE
  /\ nw' = IF frk = "none" THEN nw ELSE nw \cup {j}
  /\ Wq(<<Win("enqueue", j)>>)
  /\ UNCHANGED <<pl, lo, mk, out, rs, af, ev, seb, atb, pump, ths, tsb, dwb,
                 frk, todo, own, dq, old, cdb, nob, rqb, rfb>>

\* add() that joins a group: the group keeps its job, `replace` moves it to
\* the tail, and a debounce counts its pause again from this event.
Merge(a) ==
  /\ cl = "open"
  /\ (MERGES = 0 \/ ev < MERGES)
  /\ Candidates(a) # {}
  /\ LET x == CHOOSE y \in Candidates(a) : TRUE
         f == af[a]
     IN /\ seb' = (seb \/ ~open[x])
        /\ atb' = (atb \/ /\ f.pol = "adjacent"
                          /\ \E z \in Queued(f.core) : pos[z] > pos[x])
        /\ IF f.pol = "replace"
           THEN /\ pos' = [pos EXCEPT ![x] = hi + 1]
                /\ hi' = hi + 1
                /\ due' = (due \/ UnlinkWakes({x}))
                /\ Wq(<<Win("move", x)>>)
           ELSE /\ UNCHANGED <<pos, hi, due>>
                /\ wq' = <<>>
        /\ deb' = IF f.time = "debounce" /\ open[x]
                  THEN [deb EXCEPT ![x] =
                          IF MUT = "noRestart" /\ deb[x] # 0 THEN 2 ELSE 1]
                  ELSE deb
  /\ ev' = IF MERGES = 0 THEN ev ELSE ev + 1
  /\ UNCHANGED <<st, co, ky, pl, cn, lo, mk, out, rs, ac, af, open, thr,
                 pump, ths, tsb, dwb, frame, gh>>

\* cancel() of one job: a queued one, or the one in the window, ends; a
\* running one takes it; `cancellable: false` refuses either way. A queued
\* one says its line before it ends, in a frame when FRAMES has "remove".
\* One a call took takes the request when that call lets go of it;
\* MUT = "claimDeferOff" makes it at once.
CancelJob(j) ==
  /\ cn[j]
  /\ IF j \in own /\ MUT # "claimDeferOff"
     THEN /\ Live(j)
          /\ dq' = Defer({j}, "manual")
          /\ wq' = <<>>
          /\ UNCHANGED <<st, out, rs, mk, due, open, deb, thr, frk, todo>>
     ELSE
       \/ /\ st[j] = "queued" /\ frk = "none" /\ "remove" \in FRAMES
          /\ st' = [st EXCEPT ![j] = "out"]
          /\ rs' = [rs EXCEPT ![j] = "manual"]
          /\ due' = (due \/ UnlinkWakes({j}))
          /\ Released({j})
          /\ thr' = ThrAfterDrop({j})
          /\ frk' = "remove" /\ todo' = <<Mv("fin", j, "none")>>
          /\ MoveWq(<<Win("remove", j)>>)
          /\ UNCHANGED <<out, mk, dq>>
       \/ /\ st[j] \in {"queued", "window"}
          /\ ~(st[j] = "queued" /\ frk = "none" /\ "remove" \in FRAMES)
          /\ st' = [st EXCEPT ![j] = "done"]
          /\ out' = [out EXCEPT ![j] = "cancelled"]
          /\ rs' = [rs EXCEPT ![j] = "manual"]
          /\ due' = (due \/ WakeDrain({j}) \/ UnlinkWakes({j}))
          /\ Released({j})
          /\ thr' = ThrAfterDrop({j})
          /\ Wq(IF st[j] = "queued"
                THEN <<Win("remove", j), Win("fin", j)>>
                ELSE <<Win("fin", j)>>)
          /\ UNCHANGED <<mk, frk, todo, dq>>
       \/ /\ st[j] = "running" /\ mk[j] = "no"
          /\ mk' = [mk EXCEPT ![j] = "request"]
          /\ rs' = [rs EXCEPT ![j] = "manual"]
          /\ Wq(<<Win("heard", j)>>)
          /\ UNCHANGED <<st, out, due, open, deb, thr, frk, todo, dq>>
  /\ UNCHANGED <<jobFix, grpFix, pump, ths, tsb, dwb, own, cond, gh>>

\* cancel() of a queued job, or of the one in the window, that is not
\* cancellable: it says so and stays. Only a log needs the step.
DenyCancel(j) ==
  /\ WINDOWS
  /\ ~cn[j] /\ st[j] \in {"queued", "window"} /\ j \notin own
  /\ Wq(<<Win("refusal", j)>>)
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due, pump,
                 frame, gh>>

\* A write of the state, by another job or by externalSetState, whose
\* keepWhile this running job refuses: the rules go past `cancellable: false`.
\* The code asks them only until the body returns, and a job is over a few
\* microtasks later: a write in between cancels nothing, a behaviour with
\* no step here. The check of a log knows which bodies have returned.
RuleCancel(j) ==
  /\ st[j] = "running" /\ mk[j] = "no"
  /\ IF j \in own /\ MUT # "claimDeferOff"
     THEN /\ dq' = Defer({j}, "keep")
          /\ wq' = <<>>
          /\ UNCHANGED <<mk, rs>>
     ELSE /\ mk' = [mk EXCEPT ![j] = "rule"]
          /\ rs' = [rs EXCEPT ![j] = "keep"]
          /\ Wq(<<Win("heard", j)>>)
          /\ UNCHANGED dq
  /\ UNCHANGED <<st, out, due, jobFix, grpFix, open, deb, tim, pump, frk,
                 todo, own, cond, gh>>

\* cancelAll made whole: every queue with the window, then every running
\* job; `force` goes past `cancellable: false` in the queues only. What a
\* call took is left to it, a request to a running one waits.
CancelAllWith(force) ==
  LET D == {y \in JOBS \ Hid : /\ st[y] \in {"queued", "window"}
                               /\ (force \/ cn[y])}
      R == {y \in JOBS \ Hid : st[y] = "running" /\ cn[y] /\ mk[y] = "no"}
      Q == {y \in Hid : /\ st[y] = "running" /\ cn[y] /\ mk[y] = "no"
                        /\ dq[y] = "none"}
  IN /\ D \cup R \cup Q # {}
     /\ st' = [y \in JOBS |-> IF y \in D THEN "done" ELSE st[y]]
     /\ out' = [y \in JOBS |-> IF y \in D THEN "cancelled" ELSE out[y]]
     /\ rs' = [y \in JOBS |-> IF y \in D \cup R THEN "manual" ELSE rs[y]]
     /\ mk' = [y \in JOBS |-> IF y \in R THEN "request" ELSE mk[y]]
     /\ dq' = Defer(Q, "manual")
     /\ due' = (due \/ WakeDrain(D) \/ UnlinkWakes(D))
     /\ Released(D)
     /\ thr' = ThrAfterDrop(D)
     \* Whole at the top only without frames, where no window is kept.
     /\ wq' = <<>>
     /\ UNCHANGED <<jobFix, grpFix, pump, ths, tsb, dwb, frk, todo, own,
                    cond, gh>>

\* cancelAll in a frame: it takes a snapshot of every queue with the window
\* and the running jobs, removes the snapshot core by core, then reads the
\* running jobs again and asks each. Its own line it has none.
CancelAllCall(force) ==
  LET S == {y \in JOBS : st[y] \in {"queued", "window"}}
      T == {y \in S : force \/ cn[y]}
           \cup {y \in JOBS : st[y] = "running" /\ cn[y] /\ mk[y] = "no"}
  IN /\ S \cup T # {}
     /\ frk' = "all" /\ own' = T
     /\ todo' = Moves(InOrder(S), T) \o <<Mv("run", "none", "none")>>
     /\ wq' = <<>>
     /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due,
                    pump, dq, cond, gh>>

CancelAll ==
  \E force \in BOOLEAN :
    IF frk = "none" /\ "all" \in FRAMES
    THEN CancelAllCall(force) ELSE CancelAllWith(force)

\* close() and close() over a drain made whole: every timer goes down, the
\* window and every queue are dropped without asking, every running job is
\* asked; a refusing one is waited for. What a call took is left to it: a
\* queued one it takes out without ending, a request to one in the window
\* or running waits.
StopWork ==
  LET D == {y \in JOBS \ Hid :
              /\ st[y] \in {"queued", "window"}
              /\ (MUT = "closeKeepsQueue" => st[y] = "window")}
      O == {y \in Hid : st[y] = "queued" /\ MUT # "closeKeepsQueue"}
      R == {y \in JOBS \ Hid : st[y] = "running" /\ mk[y] = "no"
                               /\ (cn[y] \/ MUT = "closeIgnoresRefusal")}
      Q == {y \in Hid : \/ st[y] = "window"
                        \/ /\ st[y] = "running" /\ mk[y] = "no"
                           /\ (cn[y] \/ MUT = "closeIgnoresRefusal")}
      keep == MUT = "closeKeepsTimers"
  IN /\ st' = [y \in JOBS |->
                 IF y \in D THEN "done" ELSE IF y \in O THEN "out" ELSE st[y]]
     /\ out' = [y \in JOBS |-> IF y \in D THEN "cancelled" ELSE out[y]]
     /\ rs' = [y \in JOBS |-> IF y \in D \cup R THEN "closed" ELSE rs[y]]
     /\ mk' = [y \in JOBS |-> IF y \in R THEN "request" ELSE mk[y]]
     /\ dq' = Defer(Q, "closed")
     /\ open' = [y \in JOBS |-> IF y \in D \cup O THEN FALSE ELSE open[y]]
     /\ deb' = [y \in JOBS |-> IF keep /\ y \notin D \cup O THEN deb[y] ELSE 0]
     /\ thr' = IF keep THEN thr ELSE [a \in ACCS |-> FALSE]
     /\ ths' = IF keep THEN ths ELSE [a \in ACCS |-> FALSE]
     /\ cl' = "cancelling"
     /\ stopped' = TRUE
     \* Whole at the top only without frames, where no window is kept.
     /\ wq' = <<>>
     /\ UNCHANGED <<jobFix, grpFix, due, pass, drained, lch, win, said, kob,
                    fob, tsb, dwb, frk, todo, own, cond, gh>>

\* close() and close() over a drain in a frame: the call takes the window,
\* the queues and the running jobs, says its line, then takes the timers
\* down with the window, empties every queue at once, drops what it took
\* out one by one and asks the running jobs one by one.
CloseCall ==
  LET T == {y \in JOBS : \/ st[y] = "window"
                         \/ st[y] = "queued" /\ MUT # "closeKeepsQueue"
                         \/ /\ st[y] = "running" /\ mk[y] = "no"
                            /\ (cn[y] \/ MUT = "closeIgnoresRefusal")}
  IN /\ cl' = "cancelling"
     /\ stopped' = TRUE
     /\ frk' = "close" /\ own' = T
     /\ todo' = <<Mv("down", "none", "none"), Mv("drain", "none", "none"),
                  Mv("run", "none", "none")>>
     /\ MoveWq(<<Win("close", "none")>>)
     /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due,
                    pass, drained, lch, win, said, kob, fob, dq, cond,
                    gh>>

\* close(mode: drain): no new root job, the queues run, the pump is due.
\* MUT = "drainFlagAfterLine" says the line while closed and not yet
\* draining, and drains only after it.
Drain ==
  /\ cl = "open"
  /\ IF MUT = "drainFlagAfterLine" /\ frk = "none"
     THEN /\ cl' = "closing"
          /\ frk' = "drain" /\ todo' = <<Mv("flag", "none", "none")>>
          /\ MoveWq(<<Win("close", "none")>>)
          /\ UNCHANGED <<st, out, rs, open, deb, due, own, dq, cond>>
     ELSE
       /\ cl' = "draining"
       /\ due' = TRUE
       /\ IF MUT = "drainDropsQueue"
          THEN LET D == {y \in JOBS \ own : st[y] = "queued"}
               IN /\ st' = [y \in JOBS |-> IF y \in D THEN "done" ELSE st[y]]
                  /\ out' = [y \in JOBS |->
                               IF y \in D THEN "cancelled" ELSE out[y]]
                  /\ rs' = [y \in JOBS |-> IF y \in D THEN "closed" ELSE rs[y]]
                  /\ Released(D)
          ELSE UNCHANGED <<st, out, rs, open, deb>>
       /\ Wq(<<Win("close", "none")>>)
       /\ UNCHANGED frame
  /\ UNCHANGED <<jobFix, grpFix, mk, tim, pass, drained, lch, win, said, kob,
                 fob, stopped, gh>>

\* Under MUT = "drainFlagAfterLine" a close that cancels, made while the
\* drain is closed and not yet draining, does nothing.
Close ==
  \/ Drain
  \/ /\ cl \in {"open", "draining"}
     /\ IF frk = "none" /\ "close" \in FRAMES THEN CloseCall ELSE StopWork
  \/ /\ cl = "closing"
     /\ stopped' = TRUE
     /\ wq' = <<>>
     /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due, cl,
                    pass, drained, lch, win, said, kob, fob, frame, gh>>

-----------------------------------------------------------------------------
\* The moves of a frame. Each is the code between two windows; whatever the
\* code finds changed by the calls made in the windows before, it does what
\* is left to do and nothing more.

\* The group a call found first if the call removes the taken groups before
\* it starts the interval once the last of them is over: after the window
\* of its end, so at the start of the next move. One that left the queue
\* meanwhile starts none.
ArmNow(a) ==
  /\ cond[a] # "none" /\ st[cond[a]] = "queued"
  /\ ~\E y \in own : ac[y] = a /\ st[y] \in {"queued", "out"}
ThrA == [a \in ACCS |-> thr[a] \/ ArmNow(a)]
CondA == [a \in ACCS |->
            IF cond[a] = "none" \/ ArmNow(a) \/ st[cond[a]] # "queued"
            THEN "none" ELSE cond[a]]

\* A taken queued job leaves the queue, its end decided, and says its line;
\* one a close made whole took out already says none.
MoveOut(y) ==
  IF st[y] = "queued"
  THEN /\ st' = [st EXCEPT ![y] = "out"]
       /\ rs' = [rs EXCEPT ![y] = FrameWhy]
       /\ due' = (due \/ UnlinkWakes({y}))
       /\ Released({y})
       /\ thr' = ThrAfterDropOf(ThrA, {y})
       /\ MoveWq(<<Win("remove", y)>>)
       /\ UNCHANGED <<out, mk, own, dq>>
  ELSE /\ rs' = IF st[y] = "out" THEN [rs EXCEPT ![y] = FrameWhy] ELSE rs
       /\ thr' = ThrA
       /\ wq' = <<>>
       /\ UNCHANGED <<st, out, mk, due, open, deb, own, dq>>

\* A job taken out, or the one in the window, ends.
MoveFin(y) ==
  IF st[y] \in {"out", "window"}
  THEN /\ st' = [st EXCEPT ![y] = "done"]
       /\ out' = [out EXCEPT ![y] = "cancelled"]
       /\ rs' = IF st[y] = "window" THEN [rs EXCEPT ![y] = FrameWhy] ELSE rs
       /\ due' = (due \/ WakeDrain({y}))
       /\ Released({y})
       /\ own' = own \ {y}
       /\ dq' = [dq EXCEPT ![y] = "none"]
       /\ thr' = ThrA
       /\ MoveWq(<<Win("fin", y)>>)
       /\ UNCHANGED mk
  ELSE /\ own' = own \ {y}
       /\ dq' = [dq EXCEPT ![y] = "none"]
       /\ thr' = ThrA
       /\ wq' = <<>>
       /\ UNCHANGED <<st, out, rs, mk, due, open, deb>>

\* A job the call did not take turns its removal down, if it still waits.
MoveDeny(y) ==
  /\ MoveWq(IF st[y] \in {"queued", "window"}
            THEN <<Win("refusal", y)>> ELSE <<>>)
  /\ thr' = ThrA
  /\ UNCHANGED <<st, out, rs, mk, due, open, deb, own, dq>>

\* A running job the call took is asked; one it no longer has, or that is
\* asked already, is not.
MoveCancel(y) ==
  LET asks == y \in own /\ st[y] = "running" /\ mk[y] = "no"
  IN /\ mk' = IF asks THEN [mk EXCEPT ![y] = "request"] ELSE mk
     /\ rs' = IF asks THEN [rs EXCEPT ![y] = FrameWhy] ELSE rs
     /\ own' = own \ {y}
     /\ dq' = [dq EXCEPT ![y] = "none"]
     /\ thr' = ThrA
     /\ MoveWq(IF asks THEN <<Win("heard", y)>> ELSE <<>>)
     /\ UNCHANGED <<st, out, due, open, deb>>

\* The running job of the key is asked for the new job n, if n still lives;
\* the line says what came of it even when it is not cancellable or asked
\* already. Not asked, the job takes what waited for it. MUT =
\* "restartForEnded" asks it for an n that is over too.
MoveRestart(r, n) ==
  LET acts == Live(n) \/ MUT = "restartForEnded"
      asks == /\ acts /\ r \in own /\ st[r] = "running" /\ mk[r] = "no"
              /\ MUT # "restartNoCancel"
      later == ~asks /\ Applies(r)
  IN /\ mk' = IF asks THEN [mk EXCEPT ![r] = "request"]
              ELSE IF later THEN [mk EXCEPT ![r] = AskOf(r)] ELSE mk
     /\ rs' = IF asks THEN [rs EXCEPT ![r] = "replaced"]
              ELSE IF later THEN [rs EXCEPT ![r] = dq[r]] ELSE rs
     /\ own' = own \ {r}
     /\ dq' = [dq EXCEPT ![r] = "none"]
     /\ rqb' = (rqb \/ (Live(n) /\ r \in own /\ mk'[r] = "no"))
     /\ rfb' = (rfb \/ (~Live(n) /\ mk'[r] # mk[r]))
     /\ thr' = ThrA
     /\ MoveWq(IF ~acts THEN <<>>
               ELSE IF asks THEN <<Win("heard", r), Win("restart", r)>>
               ELSE <<Win("restart", r)>>)
     /\ UNCHANGED <<st, out, due, open, deb>>

\* close: the timers go down and the job in the window ends.
MoveDown ==
  LET W == {y \in JOBS : st[y] = "window"}
      keep == MUT = "closeKeepsTimers"
  IN /\ st' = [y \in JOBS |-> IF y \in W THEN "done" ELSE st[y]]
     /\ out' = [y \in JOBS |-> IF y \in W THEN "cancelled" ELSE out[y]]
     /\ rs' = [y \in JOBS |-> IF y \in W THEN "closed" ELSE rs[y]]
     /\ open' = [y \in JOBS |-> IF y \in W THEN FALSE ELSE open[y]]
     /\ deb' = [y \in JOBS |-> IF keep /\ y \notin W THEN deb[y] ELSE 0]
     /\ thr' = IF keep THEN ThrA ELSE [a \in ACCS |-> FALSE]
     /\ ths' = IF keep THEN ths ELSE [a \in ACCS |-> FALSE]
     /\ own' = own \ W
     /\ dq' = [y \in JOBS |-> IF y \in W THEN "none" ELSE dq[y]]
     /\ MoveWq(IF W = {} THEN <<>> ELSE <<Win("fin", CHOOSE y \in W : TRUE)>>)
     /\ UNCHANGED <<mk, due>>

\* close: every queue is emptied at once, and what it held is dropped one by
\* one after. MUT = "closeDropsAsItDrains" leaves the queues as they are,
\* and each drop takes its job out itself.
MoveDrain ==
  LET D == IF MUT = "closeKeepsQueue" THEN {}
           ELSE {y \in JOBS : st[y] = "queued"}
      E == IF MUT = "closeDropsAsItDrains" THEN {} ELSE D
  IN /\ st' = [y \in JOBS |-> IF y \in E THEN "out" ELSE st[y]]
     /\ rs' = [y \in JOBS |-> IF y \in E THEN "closed" ELSE rs[y]]
     /\ Released(E)
     /\ thr' = ThrA
     /\ todo' = Each("drop", InOrder(D)) \o Tail(todo)
     /\ wq' = <<>>
     /\ UNCHANGED <<out, mk, due, own, dq>>

\* close: a job the queue gave up ends.
MoveDrop(y) ==
  IF st[y] = "out"
  THEN /\ st' = [st EXCEPT ![y] = "done"]
       /\ out' = [out EXCEPT ![y] = "cancelled"]
       /\ due' = (due \/ WakeDrain({y}))
       /\ own' = own \ {y}
       /\ dq' = [dq EXCEPT ![y] = "none"]
       /\ thr' = ThrA
       /\ MoveWq(<<Win("fin", y)>>)
       /\ UNCHANGED <<rs, mk, open, deb>>
  ELSE IF st[y] = "queued" /\ MUT = "closeDropsAsItDrains"
  THEN /\ st' = [st EXCEPT ![y] = "done"]
       /\ out' = [out EXCEPT ![y] = "cancelled"]
       /\ rs' = [rs EXCEPT ![y] = "closed"]
       /\ due' = (due \/ WakeDrain({y}))
       /\ Released({y})
       /\ own' = own \ {y}
       /\ dq' = [dq EXCEPT ![y] = "none"]
       /\ thr' = ThrA
       /\ MoveWq(<<Win("fin", y)>>)
       /\ UNCHANGED mk
  ELSE /\ own' = own \ {y}
       /\ dq' = [dq EXCEPT ![y] = "none"]
       /\ thr' = ThrA
       /\ wq' = <<>>
       /\ UNCHANGED <<st, out, rs, mk, due, open, deb>>

\* The orders the code may ask the running jobs of S in: core by core, and
\* in a pool in the order they started, which the model does not keep.
RunOrders(S) ==
  LET n == Cardinality(S)
  IN {s \in [1..n -> S] :
        /\ \A i, k \in 1..n : i # k => s[i] # s[k]
        /\ \A i \in 1..n - 1 : CoreIdx(co[s[i]]) <= CoreIdx(co[s[i + 1]])}

\* cancelAll and close: the running jobs are read again, each to be asked.
MoveRun ==
  /\ \E s \in RunOrders({y \in own : st[y] = "running"}) :
       todo' = Each("cancel", s) \o Tail(todo)
  /\ thr' = ThrA
  /\ wq' = <<>>
  /\ UNCHANGED <<st, out, rs, mk, due, open, deb, own, dq>>

\* MUT = "keepClearsAfterLine": the replacement collects the jobs of the key
\* queued or in the window only now, after its line.
MoveCollect(j) ==
  LET L == {y \in JOBS \ ({j} \cup own) :
              /\ st[y] \in {"queued", "window"}
              /\ co[y] = co[j] /\ ky[y] = ky[j]}
      T == {y \in L : cn[y]}
  IN /\ own' = own \cup T
     /\ todo' = Moves(InOrder(L), T) \o Tail(todo)
     /\ thr' = ThrA
     /\ wq' = <<>>
     /\ UNCHANGED <<st, out, rs, mk, due, open, deb, dq>>

\* MUT = "drainFlagAfterLine": the drain begins after its line.
MoveFlag ==
  /\ cl' = "draining"
  /\ due' = TRUE
  /\ thr' = ThrA
  /\ wq' = <<>>
  /\ UNCHANGED <<st, out, rs, mk, open, deb, own, dq>>

\* MUT = "cancelAllLiveQueue": cancelAll reads the queues again before each
\* removal and takes what came to them meanwhile.
Fresh == {y \in JOBS : st[y] = "queued" /\ cn[y] /\ y \notin own}
NeedRescan ==
  /\ MUT = "cancelAllLiveQueue" /\ frk = "all" /\ Fresh # {}
  /\ \E i \in 1..Len(todo) : todo[i].m = "run"
Rescan ==
  /\ own' = own \cup Fresh
  /\ todo' = Moves(InOrder(Fresh), Fresh) \o todo
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due, pump,
                 frk, dq, cond, cdb, rqb, rfb>>

\* The end of the new job of a restart is decided before the restart asked
\* the running job of the key: the restart lets go of it at once, and what
\* waited for it is made then. A call made in a window that wanted it and
\* ended the new job itself sees it so as if it were its own. MUT =
\* "restartForEnded" never lets go; MUT = "letGoDropsRequests" lets go
\* without making what waited and leaves it waiting.
NeedLetGo ==
  /\ frk = "keep" /\ MUT # "restartForEnded"
  /\ \E i \in 1..Len(todo) :
       todo[i].m = "restart" /\ st[todo[i].n] \in {"out", "done"}
LetGo ==
  LET i == CHOOSE i \in 1..Len(todo) : todo[i].m = "restart"
      r == todo[i].j
      makes == Applies(r) /\ MUT # "letGoDropsRequests"
  IN /\ todo' = SelectSeq(todo, LAMBDA x : x.m # "restart")
     /\ own' = own \ {r}
     /\ mk' = IF makes THEN [mk EXCEPT ![r] = AskOf(r)] ELSE mk
     /\ rs' = IF makes THEN [rs EXCEPT ![r] = dq[r]] ELSE rs
     /\ dq' = IF MUT = "letGoDropsRequests" THEN dq
              ELSE [dq EXCEPT ![r] = "none"]
     /\ wq' = <<>>
     /\ UNCHANGED <<st, jobFix, out, grpFix, open, deb, tim, due, pump, frk,
                    cond, cdb, rqb, rfb>>

\* The next move of the call under way.
CallStep ==
  /\ frk # "none"
  /\ IF NeedLetGo
     THEN LetGo
     ELSE IF NeedRescan
     THEN Rescan
     ELSE
       /\ todo # <<>>
       /\ LET m == Head(todo) IN
          /\ CASE m.m = "out" -> MoveOut(m.j) /\ todo' = Tail(todo)
               [] m.m = "fin" -> MoveFin(m.j) /\ todo' = Tail(todo)
               [] m.m = "deny" -> MoveDeny(m.j) /\ todo' = Tail(todo)
               [] m.m = "cancel" -> MoveCancel(m.j) /\ todo' = Tail(todo)
               [] m.m = "restart" ->
                    MoveRestart(m.j, m.n) /\ todo' = Tail(todo)
               [] m.m = "down" -> MoveDown /\ todo' = Tail(todo)
               [] m.m = "drop" -> MoveDrop(m.j) /\ todo' = Tail(todo)
               [] m.m = "drain" -> MoveDrain
               [] m.m = "run" -> MoveRun
               [] m.m = "collect" -> MoveCollect(m.j)
               [] m.m = "flag" -> MoveFlag /\ todo' = Tail(todo)
          /\ (m.m # "restart" => rqb' = rqb /\ rfb' = rfb)
          /\ (m.m # "down" => ths' = ths)
          /\ (m.m # "flag" => cl' = cl)
          /\ cdb' = (cdb \/ (m.m = "drop"
                                /\ \E z \in JOBS : st'[z] = "queued"))
       /\ cond' = CondA
       /\ UNCHANGED <<jobFix, grpFix, tsb, dwb, pass, drained, lch, win,
                      said, kob, fob, stopped, frk>>
  /\ nob' = (nob \/ \E y \in nw : st'[y] # st[y] \/ mk'[y] # mk[y])
  /\ UNCHANGED <<old, nw>>

\* The call with no move left returns; a replacement schedules the pump.
CallEnd ==
  /\ frk # "none" /\ todo = <<>>
  /\ frk' = "none"
  /\ thr' = ThrA
  /\ cond' = [a \in ACCS |-> "none"]
  /\ due' = (due \/ frk = "keep")
  /\ nw' = {}
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, ths, tsb, dwb,
                 pump, todo, own, dq, old, cdb, nob, rqb, rfb>>

-----------------------------------------------------------------------------
\* The timers fire in their own turn of the event loop, never in a pass or
\* in a call.
\* The debounce timer seals its group and brings the pump back.
DebounceFires(j) ==
  /\ deb[j] # 0 /\ pass = <<>> /\ frk = "none"
  /\ deb' = [deb EXCEPT ![j] = 0]
  /\ open' = [open EXCEPT ![j] = FALSE]
  /\ dwb' = (dwb \/ deb[j] = 2)
  /\ due' = IF MUT = "noPumpOnDebounce" THEN due ELSE TRUE
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, thr, ths, tsb, pump, frame,
                 gh>>

\* The interval ends; the pump comes back if the core has a free place and
\* a group of the accumulator waits in its queue.
ThrottleFires(a) ==
  /\ thr[a] /\ pass = <<>> /\ frk = "none"
  /\ thr' = [thr EXCEPT ![a] = FALSE]
  /\ ths' = [ths EXCEPT ![a] = FALSE]
  /\ due' = (due \/ /\ MUT # "noPumpOnThrottle"
                    /\ ~Full(af[a].core)
                    /\ \E y \in JOBS : ac[y] = a /\ st[y] = "queued")
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tsb, dwb, pump,
                 frame, gh>>

-----------------------------------------------------------------------------
\* The pump: a microtask, one pass over the cores in their order. A call
\* under way is synchronous: the pass waits for it to return.
PassStart ==
  /\ due /\ pass = <<>> /\ frk = "none"
  /\ due' = FALSE /\ pass' = Order /\ drained' = 0 /\ lch' = FALSE
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, cl, win,
                 said, kob, fob, stopped, frame, gh>>

\* The step of the head core is over: on to the next core; the pass that found
\* every core drained ends the drain and takes the timers left down.
Advance(d) ==
  LET ends == Tail(pass) = <<>> /\ Draining /\ drained + d = Len(Order)
  IN /\ pass' = Tail(pass)
     /\ drained' = drained + d
     /\ lch' = FALSE
     /\ cl' = IF ends THEN "closed" ELSE cl
     /\ thr' = IF ends THEN [a \in ACCS |-> FALSE] ELSE thr
     /\ ths' = IF ends THEN [a \in ACCS |-> FALSE] ELSE ths

\* One move of the step of the head core: stop on a close that cancels, end
\* the step on a full core, or on an empty choice once it is drained, say an
\* empty choice otherwise, or take the next job into the window of its rules,
\* sealing it if it is a group.
Step ==
  /\ pass # <<>> /\ win = "none" /\ ~said /\ frk = "none"
  /\ LET c == Head(pass) IN
     CASE cl \in {"cancelling", "closed"} ->
            /\ pass' = <<>>
            /\ UNCHANGED <<st, drained, lch, cl, win, said, kob, fob, open,
                           deb, tim>>
       [] Full(c) ->
            /\ Advance(IF MUT = "drainEndsEarly" /\ ~IsPool(c) /\ Draining
                          /\ Queued(c) = {} THEN 1 ELSE 0)
            /\ UNCHANGED <<st, win, said, kob, fob, open, deb, tsb, dwb>>
       [] Ready(c) # {} ->
            LET x == Pick(c)
                seal == MUT # "noSealOnTake"
            IN
              /\ st' = [st EXCEPT ![x] = "window"]
              /\ win' = x
              /\ open' = [open EXCEPT ![x] = IF seal THEN FALSE ELSE open[x]]
              /\ deb' = [deb EXCEPT ![x] = IF seal THEN 0 ELSE deb[x]]
              /\ dwb' = (dwb \/ deb[x] # 0)
              /\ kob' = (kob \/ \E y \in Queued(c) :
                           /\ IsPool(c) /\ y # x /\ ky[x] # NOKEY
                           /\ ky[y] = ky[x] /\ pos[y] < pos[x])
              /\ fob' = (fob \/ \E y \in Ready(c) : pos[y] < pos[x])
              /\ UNCHANGED <<pass, drained, lch, cl, said, thr, ths, tsb>>
       [] /\ Draining /\ Queued(c) = {}
          /\ (IsPool(c) => ~lch /\ Running(c) = {}) ->
            /\ Advance(1)
            /\ UNCHANGED <<st, win, said, kob, fob, open, deb, tsb, dwb>>
       [] OTHER ->
            /\ said' = TRUE
            /\ UNCHANGED <<st, pass, drained, lch, cl, win, kob, fob, open,
                           deb, tim>>
  /\ wq' = <<>>
  /\ UNCHANGED <<jobFix, mk, out, rs, grpFix, due, stopped, frame, gh>>

\* The empty step has said its line, and the caller's code in Solo.debug has
\* done whatever it did: the step returns.
LineSaid ==
  /\ said /\ frk = "none"
  /\ said' = FALSE
  /\ Advance(0)
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, due, win, kob,
                 fob, stopped, tsb, dwb, frame, gh>>

\* The rules of the job in the window answer: it starts, or it is turned down.
\* The start of a throttle group begins the interval of its accumulator
\* again; a refusal begins none.
Decide ==
  /\ win # "none" /\ st[win] = "window" /\ frk = "none"
  /\ LET a == ac[win] IN
     \/ /\ st' = [st EXCEPT ![win] = "running"]
        /\ lch' = TRUE
        /\ IF a # "none" /\ af[a].time \in {"throttle", "late"}
           THEN /\ thr' = [thr EXCEPT ![a] = TRUE]
                /\ ths' = [ths EXCEPT ![a] = TRUE]
                /\ tsb' = (tsb \/ ths[a])
           ELSE UNCHANGED <<thr, ths, tsb>>
        /\ UNCHANGED <<out, rs, due, open, deb>>
     \/ /\ st' = [st EXCEPT ![win] = "done"]
        /\ out' = [out EXCEPT ![win] = "cancelled"]
        /\ rs' = [rs EXCEPT ![win] = "rules"]
        /\ due' = (due \/ WakeDrain({win}))
        /\ Released({win})
        /\ UNCHANGED <<lch, thr, ths, tsb>>
  /\ win' = "none"
  /\ wq' = <<>>
  /\ UNCHANGED <<jobFix, mk, grpFix, cl, pass, drained, said, kob, fob,
                 stopped, dwb, frame, gh>>

\* The rules ended their own job, by a cancel, cancelAll or close made from
\* in there: the step goes on without launching it.
WindowEnded ==
  /\ win # "none" /\ st[win] = "done" /\ frk = "none"
  /\ win' = "none"
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, cl, due,
                 pass, drained, lch, said, kob, fob, stopped, frame, gh>>

\* A running job ends, never in the synchronous code of a pass or a call; a
\* taken cancellation decides its outcome. Its end brings the pump back.
BodyEnd(j) ==
  /\ st[j] = "running" /\ pass = <<>> /\ frk = "none"
  /\ st' = [st EXCEPT ![j] = "done"]
  /\ out' = [out EXCEPT ![j] =
               IF mk[j] # "no" /\ MUT # "markIgnored"
               THEN "cancelled" ELSE "done"]
  /\ due' = IF MUT = "noPumpOnEnd" THEN due ELSE TRUE
  /\ Released({j})
  /\ wq' = <<>>
  /\ UNCHANGED <<jobFix, mk, rs, grpFix, tim, pump, frame, gh>>

\* A close that cancels finishes once the last running job is over.
FinishClose ==
  /\ cl = "cancelling" /\ pass = <<>> /\ frk = "none"
  /\ \A j \in JOBS : st[j] # "running"
  /\ cl' = "closed"
  /\ wq' = <<>>
  /\ UNCHANGED <<st, jobFix, mk, out, rs, grpFix, open, deb, tim, due, pass,
                 drained, lch, win, said, kob, fob, stopped, frame, gh>>

\* A call made in a window that ended the new job of a restart lets go of the
\* running job at once, before anything else happens.
Next ==
  IF NeedLetGo THEN CallStep
  ELSE
    \/ \E j \in JOBS : \/ Enqueue(j) \/ CancelJob(j) \/ RuleCancel(j)
                       \/ BodyEnd(j) \/ DebounceFires(j) \/ DenyCancel(j)
    \/ \E j \in JOBS, a \in ACCS : AddNew(j, a)
    \/ \E a \in ACCS : Merge(a) \/ ThrottleFires(a)
    \/ CancelAll \/ Close
    \/ PassStart \/ Step \/ LineSaid \/ Decide \/ WindowEnded \/ FinishClose
    \/ CallStep \/ CallEnd

\* Weak fairness. A step a frame blocks is enabled between two outside calls
\* only, so an endless run of outside cancelAll calls, each with a frame,
\* keeps the pump from ever being taken: the configurations that check
\* liveness carry no "all" frame. Strong fairness of those steps would let
\* them in, but it makes the checks of liveness many times slower.
Fair ==
  /\ WF_vars(PassStart) /\ WF_vars(Step) /\ WF_vars(Decide)
  /\ WF_vars(LineSaid) /\ WF_vars(WindowEnded) /\ WF_vars(FinishClose)
  /\ WF_vars(CallStep) /\ WF_vars(CallEnd)
  /\ \A j \in JOBS : WF_vars(BodyEnd(j)) /\ WF_vars(DebounceFires(j))
  /\ \A a \in ACCS : WF_vars(ThrottleFires(a))

Spec == Init /\ [][Next]_vars /\ Fair

-----------------------------------------------------------------------------
\* Every job has an outcome once it is over, and only then.
OneOutcome == \A j \in JOBS : (st[j] = "done") <=> (out[j] # "none")

\* Invariant 1: a lane runs one root job at a time, the window included.
LaneSerial ==
  \A c \in Cores : ~IsPool(c) => Cardinality(Busy(c)) <= 1

\* A pool runs no more than `concurrency` root jobs, the window included.
PoolBound ==
  \A c \in Cores : IsPool(c) => Cardinality(Busy(c)) <= Cap(c)

\* Two jobs of one key never run together in a pool.
KeyAlone ==
  \A c \in Cores, k \in KEYS :
    IsPool(c) => Cardinality({j \in Busy(c) : ky[j] = k}) <= 1

\* The order of a key in a pool is strict: no job starts while one of its
\* key queued before it waits, a group waiting for its window included.
KeyOrder == ~kob

\* Only a job that waits for its key or its window is overtaken: none starts
\* while a ready one queued before it.
NoOvertake == ~fob

\* Invariant 3: a job that took a cancellation ends Cancelled.
MarkDecides ==
  \A j \in JOBS : st[j] = "done" /\ mk[j] # "no" => out[j] = "cancelled"

\* `cancellable: false` refuses every cancellation but that of the rules.
RefusalHolds ==
  \A j \in JOBS : ~cn[j] => mk[j] \in {"no", "rule"}

\* `droppable` hands back the live job of the key, so two droppable jobs of
\* one key never go on in one core together once the calls have returned: a
\* call made in a window does not see a job the outer call took.
DroppableAlone ==
  frk = "none" =>
    \A c \in Cores, k \in KEYS :
      Cardinality({j \in JOBS : co[j] = c /\ ky[j] = k /\ pl[j] = "drop"
                                /\ GoingOn(j)}) <= 1

\* A `keepLatest` or `restart` call ends every cancellable job of its key it
\* found queued or in the window of the rules: once the calls have returned
\* none of them waits, wherever `first: true` put the new job.
KeepLatest ==
  frk = "none" => \A j \in old : st[j] \notin {"queued", "window"}

\* A restart, by its move or made whole, leaves no cancellable running job
\* of its key unasked while the new job lives: the call asks one it holds,
\* and one another call took holds the request until that call lets go.
RestartCancels == ~rqb

\* The restart move asks the running job for a new job that lives only.
RestartForLive == ~rfb

\* After a close that cancels has returned nothing waits in a queue or a
\* window.
NothingQueuedAfterStop ==
  cl \in {"cancelling", "closed"} /\ frk = "none" =>
    \A j \in JOBS : st[j] \notin {"queued", "window"}

\* Invariant 7: a closed controller has nothing left once the calls have
\* returned.
ClosedQuiet ==
  cl = "closed" /\ frk = "none" => \A j \in JOBS : st[j] \in {"new", "done"}

\* A drain drops nothing it accepted: only a close that cancels drops.
DrainKeeps == ~stopped => \A j \in JOBS : rs[j] # "closed"

\* Whenever nothing runs synchronously and no pump is due, no core has a free
\* place and a ready job: the queue does not stand still.
NoIdleStall ==
  (pass = <<>> /\ ~due /\ cl \in {"open", "draining"} /\ frk = "none") =>
    \A c \in Cores : Full(c) \/ Ready(c) = {}

\* A drain with nothing running, no pump due and no timer that brings the
\* pump back would never end.
DrainNotStuck ==
  (pass = <<>> /\ ~due /\ Draining /\ frk = "none") =>
    \/ \E j \in JOBS : st[j] = "running" \/ deb[j] # 0
    \/ \E a \in ACCS : thr[a] /\ \E j \in JOBS : ac[j] = a /\ st[j] = "queued"

\* A group takes events only in the queue, and only there its debounce timer
\* runs: the pump seals the group it takes, and a call lets go of the group
\* it takes out of the queue.
OpenOnlyQueued ==
  \A j \in JOBS : /\ open[j] => st[j] = "queued"
                  /\ deb[j] # 0 => open[j]

\* No event joins a sealed group.
SealedTakesNothing == ~seb

\* An event of `adjacent` joins only the group at the tail of the queue.
AdjacentTail == ~atb

\* No group of a throttle starts within the interval of the last start.
ThrottleSpacing == ~tsb

\* A debounce group goes out before a pause after its last event.
DebounceWaits == ~dwb

\* A close that cancels takes every timer down once it has returned, and so
\* does the end of a drain.
TimersDown ==
  cl \in {"cancelling", "closed"} /\ frk = "none" =>
    /\ \A j \in JOBS : deb[j] = 0
    /\ \A a \in ACCS : ~thr[a]

\* A call returns with nothing taken, nothing taken out and nothing left to
\* do.
CallsEnd ==
  frk = "none" =>
    /\ own = {} /\ todo = <<>>
    /\ \A j \in JOBS : st[j] # "out"
    /\ \A a \in ACCS : cond[a] = "none"

\* A close empties every queue before it ends the first job it dropped.
CloseDrainsFirst == ~cdb

\* A job queued from a window of a call is no job of that call: no move of
\* the call ends or asks it.
NewOutlives == ~nob

\* A close that cancels wins over a drain: once one was called and the
\* calls have returned, the controller cancels or is closed.
CancelBeatsDrain ==
  stopped /\ frk = "none" => cl \in {"cancelling", "closed"}

\* The job a call took is ended or asked by that call alone, for the reason
\* of the call.
ClaimHolds ==
  \A j \in own : st[j] = "done" \/ mk[j] # "no" => rs[j] = FrameWhy

\* A request made of a taken job is not lost: once the calls have returned,
\* a running job a request waits for has taken one.
AskedTaken ==
  frk = "none" =>
    \A j \in JOBS : st[j] = "running" /\ dq[j] # "none" => mk[j] # "no"

\* A call under way can always make its next move or return.
FrameMoves == frk # "none" => ENABLED CallStep \/ ENABLED CallEnd

\* Liveness: a close ends, and no job waits in a queue for good.
CloseEnds == (cl # "open") ~> (cl = "closed")
NoStarve == \A j \in JOBS : (st[j] = "queued") ~> (st[j] # "queued")

Sym == Permutations(JOBS) \cup Permutations(KEYS) \cup Permutations(ACCS)

\* What TLC tells states apart by. A job that is over matters only by its
\* outcome, whether it took a cancellation and whether a close cancelled it;
\* the places of the live ones only by their order in their core, since a new
\* place is always before or after all of them. The windows of the last step
\* are not state: the check of a log reads them, a run of TLC does not. The
\* jobs queued from a window of the call under way are: a step of the frame
\* that touches one raises nob, and a state that glued it to a job queued
\* before the call would lose that. The jobs a keep doomed are not: every
\* one of them is over outside a frame and cannot be queued again.
Rank(j) ==
  Cardinality({y \in JOBS : Live(y) /\ co[y] = co[j] /\ pos[y] < pos[j]})
JobView(j) ==
  CASE st[j] = "new" -> <<"new">>
    [] st[j] = "done" -> <<"done", out[j], mk[j] # "no", rs[j] = "closed">>
    [] st[j] = "out" -> <<"out", co[j], ky[j], pl[j], cn[j], mk[j], rs[j],
                          ac[j]>>
    [] OTHER -> <<st[j], co[j], ky[j], pl[j], cn[j], Rank(j), mk[j],
                  rs[j] = "closed", ac[j], open[j], deb[j]>>
View == <<[j \in JOBS |-> JobView(j)], af, thr, ev, cl, due, pass, drained,
          lch, win, said, kob, fob, stopped, ths, seb, atb, tsb, dwb, cdb,
          nob, rqb, rfb, frk, todo, own, dq, cond, nw>>
=============================================================================

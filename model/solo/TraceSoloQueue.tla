--------------------------- MODULE TraceSoloQueue ---------------------------
(* A log of the real SoloLanes against the model: TLC looks for a behaviour
   of SoloQueue that goes through the log event by event. The calls of the
   log and the moves of the pump it saw are steps of the model; the moves
   it did not see TLC finds itself. After an event that carries a snapshot
   the model shows what the code showed. The log is passed once the model
   explained its last event: the invariant Unfinished breaks there.

   A call of the first level, of the test or of a callback of a pass, is
   its entry into the model: it opens a frame or is made whole. Its windows
   of foreign code are the windows the model gave, in their order: each one
   takes the head of `wq`. The moves of a frame are steps of their own,
   between the windows; the `ret` of the call comes once the model has no
   window left and the frame is over. A call made in a window of a call is
   made whole: its own windows the log does not have.

   The runner writes the module TraceLog next to this one: Log, the events
   of the log, each call with `upto`, the number of its `ret`, and LogAccs,
   its accumulators. Every value of a log is a string, NOKEY is the string
   "nokey" among them.                                                     *)
EXTENDS SoloQueue, TraceLog

VARIABLES
  i,      \* the events of the log explained so far
  ended,  \* the jobs whose `end` came: their bodies may end now
  back,   \* the jobs of `ended` the window under way says are not over
          \* and have their body returned: their rules cancel them no more
  phase,  \* "call", or "flush" or "elapse" until its `quiet`
  ans,    \* the answer of the rules in the window: "none", TRUE, FALSE
  cb,     \* the callback of the pass under way: "none", "window", "said"
  inCall, \* the event of the call of the first level under way, or 0
  cw,     \* its window under way: "none", "line", "fin", "heard"
  inner,  \* the event of the call made in that window, until its `ret`, or 0
  nfk,    \* the frame there was when that call came
  saved   \* the windows of the outer call still to come when it came

trace == <<i, ended, back, phase, ans, cb, inCall, cw, inner, nfk, saved>>

\* What every model step of the check keeps but `wq`.
noWq == <<st, mk, out, rs, open, deb, due, jobFix, grpFix, tim, pump, frame,
          gh>>

\* The event to explain next.
e == Log[i + 1]
Has(f) == f \in DOMAIN e
Elems(s) == {s[n] : n \in DOMAIN s}

CallWins == {"line", "fin", "heard"}

\* No microtask is left: no pass, no pump due, no body whose `end` came
\* still running and no close left to finish. The bodies without `end` and
\* the timers do not count.
Settled == pass = <<>> /\ ~due /\ (\A j \in ended : st[j] # "running")
             /\ ~ENABLED FinishClose

\* The bodies whose `end` came and that are over.
Finished == {j \in ended : st[j] # "running"}

-----------------------------------------------------------------------------
\* The class of a reason, as the outcome in the code names it.
Why(r) == CASE r \in {"rules", "keep"} -> "rules"
            [] r \in {"closed", "closedEnq"} -> "closed"
            [] OTHER -> r

\* After the step the model shows the snapshot s of the code: the stage and
\* the outcome of every job, the reason and `started` of a cancelled one,
\* whether a running one took a cancellation, the queue of every core in
\* its order and the state of the controller.
SnapAfter(s) ==
  /\ cl' = s.cl
  /\ \A j \in JOBS :
       IF j \in DOMAIN s.jobs
       THEN LET r == s.jobs[j] IN
            /\ st'[j] = r.st
            /\ out'[j] = r.out
            /\ IF r.out = "cancelled"
               THEN r.why = Why(rs'[j]) /\ r.started = (mk'[j] # "no")
               ELSE r.why = "none" /\ r.started = "none"
            /\ r.taken = (st'[j] = "running" /\ mk'[j] # "no")
       ELSE st'[j] = "new"
  /\ \A c \in Cores :
       LET q == s.queues[c] IN
       /\ Queued(c)' = Elems(q)
       /\ \A n \in 1..(Len(q) - 1) : pos'[q[n]] < pos'[q[n + 1]]

\* A call of the first level: of the test, or of the callback of a pass it
\* names.
Top == /\ inCall = 0
       /\ IF Has("in") THEN phase # "call" /\ cb = e.in
          ELSE phase = "call" /\ cb = "none"

\* A call made in the window of the call under way that it names.
InWin == /\ Has("in") /\ e.in \in CallWins
         /\ inCall # 0 /\ inner = 0 /\ cw = e.in

-----------------------------------------------------------------------------
\* The step of the model for the call e; R is its `ret`.

\* enqueue: the core, key, policy, cancellable and place of the log; the
\* job it returns is the one queued, or for a refused duplicate the live
\* job of the key.
ActEnqueue(R) ==
  LET j == e.job IN
  /\ Enqueue(j)
  /\ co'[j] = e.core /\ ky'[j] = e.key /\ pl'[j] = e.pol /\ cn'[j] = e.cn
  /\ st'[j] = "queued" => pos'[j] = (IF e.first THEN lo - 1 ELSE hi + 1)
  /\ IF rs'[j] = "dup"
     THEN /\ R.job # j /\ co[R.job] = e.core /\ ky[R.job] = e.key
          /\ GoingOn(R.job)
     ELSE R.job = j

\* add: a new group of the name the `ret` gives, an event joined to the group
\* it names, or an event refused after a close, a refused job of the
\* accumulator's core and key.
ActAdd(R) ==
  LET a == e.acc IN
  CASE R.got = "new" -> AddNew(R.job, a)
    [] R.got = "merge" ->
         Merge(a) /\ (CHOOSE y \in Candidates(a) : TRUE) = R.group
    [] OTHER ->
         LET j == R.job IN
         /\ Enqueue(j)
         /\ co'[j] = af[a].core /\ ky'[j] = af[a].key
         /\ cn'[j] = af[a].cn /\ pl'[j] = "seq" /\ rs'[j] = "closedEnq"

\* A call the model has no move for changes nothing; the snapshot says
\* whether it should have. A cancel of a job that may not be cancelled says
\* so.
ActCancel ==
  IF ENABLED CancelJob(e.job) THEN CancelJob(e.job)
  ELSE IF ENABLED DenyCancel(e.job) THEN DenyCancel(e.job)
  ELSE UNCHANGED vars

\* `force` comes from the log: the model must not pick the one that moves.
AllOf(force) == IF frk = "none" /\ "all" \in FRAMES
                THEN CancelAllCall(force) ELSE CancelAllWith(force)
ActCancelAll ==
  IF ENABLED AllOf(e.force) THEN AllOf(e.force) ELSE UNCHANGED vars

\* A close that cancels: every way of Close but the drain.
Stop == Close /\ (cl' = "cancelling" \/ cl = "closing")
ActClose ==
  IF e.mode = "drain"
  THEN IF ENABLED Drain THEN Drain ELSE UNCHANGED vars
  ELSE IF ENABLED Stop THEN Stop ELSE UNCHANGED vars

\* keep: the doomed job or the doomed accumulator, and the running jobs it
\* names, checked against the model when it comes; its rules cancel them
\* one by one after, each a step of its own.
KeepJobs(c) == Elems(c.jobs)
KeepEntry ==
  /\ cl # "closed"
  /\ IF Has("acc")
     THEN KeepJobs(e) = {y \in JOBS : ac[y] = e.acc /\ st[y] = "running"}
     ELSE /\ KeepJobs(e) = {e.job}
          /\ ac[e.job] = "none" /\ st[e.job] = "running"

Act(R) ==
  CASE e.do = "enqueue" -> ActEnqueue(R)
    [] e.do = "add" -> ActAdd(R)
    [] e.do = "cancel" -> ActCancel
    [] e.do = "cancelAll" -> ActCancelAll
    [] e.do = "close" -> ActClose
    [] e.do = "keep" -> KeepEntry /\ UNCHANGED vars

\* A job a keep is done with: its rules took it, may not take it, or wait
\* for the call that took it. A job the window names in `back` takes no
\* step: the code asks its rules no more.
Kept(j) == \/ ~ENABLED RuleCancel(j)
           \/ j \in own /\ MUT # "claimDeferOff" /\ dq[j] # "none"
KeepStep(J) == \E j \in J \ back : ~Kept(j) /\ RuleCancel(j)
KeepDone(c) == c.do = "keep" => \A j \in KeepJobs(c) \ back : Kept(j)

-----------------------------------------------------------------------------
\* A call of the first level: the model takes its entry.
DoCall ==
  /\ Top
  /\ Act(Log[e.upto])
  /\ i' = i + 1 /\ inCall' = i + 1 /\ cw' = "none"
  /\ UNCHANGED <<ended, back, phase, ans, cb, inner, nfk, saved>>

\* A call in a window of a call: made whole before its `ret`. What windows
\* of the outer call were still to come wait for that `ret`.
DoNested ==
  /\ InWin
  /\ Act(Log[e.upto])
  /\ i' = i + 1 /\ inner' = i + 1 /\ nfk' = frk /\ saved' = wq
  /\ UNCHANGED <<ended, back, phase, ans, cb, inCall, cw>>

\* ret: the call is over and the model shows what the code showed. A
\* nested call has made its frame whole, if it opened one; the call of the
\* first level has no window left and no frame.
DoRet ==
  IF inner # 0
  THEN /\ frk = nfk /\ ~NeedLetGo /\ KeepDone(Log[inner])
       /\ wq' = saved
       /\ UNCHANGED noWq
       /\ SnapAfter(e.snap)
       /\ i' = i + 1 /\ inner' = 0 /\ nfk' = "none" /\ saved' = <<>>
       /\ UNCHANGED <<ended, back, phase, ans, cb, inCall, cw>>
  ELSE /\ inCall # 0
       /\ wq = <<>> /\ frk = "none" /\ KeepDone(Log[inCall])
       /\ UNCHANGED vars
       /\ SnapAfter(e.snap)
       /\ i' = i + 1 /\ inCall' = 0 /\ cw' = "none"
       /\ UNCHANGED <<ended, back, phase, ans, cb, inner, nfk, saved>>

\* A window of the call under way: the next window the model gave. A line
\* has the kind of that window, `fin` and `heard` its job, and the job of
\* `fin` is over. Which bodies are over and which have returned the window
\* says, as a window of the pass does.
DoWin ==
  /\ inCall # 0 /\ inner = 0
  /\ wq # <<>>
  /\ CASE e.do = "line" -> Head(wq).k = e.kind
       [] e.do = "fin" -> Head(wq) = Win("fin", e.job) /\ st[e.job] = "done"
       [] OTHER -> Head(wq) = Win("heard", e.job)
  /\ Finished = Elems(e.done)
  /\ wq' = Tail(wq)
  /\ UNCHANGED noWq
  /\ i' = i + 1 /\ cw' = e.do /\ back' = Elems(e.back)
  /\ UNCHANGED <<ended, phase, ans, cb, inCall, inner, nfk, saved>>

\* end: a body that started may end from now on, once.
DoEnd ==
  /\ IF Has("in") /\ e.in \in CallWins THEN InWin ELSE Top
  /\ st[e.job] = "running" /\ e.job \notin ended
  /\ UNCHANGED vars
  /\ i' = i + 1 /\ ended' = ended \cup {e.job}
  /\ UNCHANGED <<back, phase, ans, cb, inCall, cw, inner, nfk, saved>>

\* flush and elapse: the microtasks and the timers run until `quiet`.
DoRun ==
  /\ Top
  /\ UNCHANGED vars
  /\ i' = i + 1 /\ phase' = e.do
  /\ UNCHANGED <<ended, back, ans, cb, inCall, cw, inner, nfk, saved>>

DoQuiet ==
  /\ inCall = 0 /\ phase # "call" /\ cb = "none" /\ Settled
  /\ UNCHANGED vars
  /\ SnapAfter(e.snap)
  /\ i' = i + 1 /\ phase' = "call" /\ back' = {}
  /\ UNCHANGED <<ended, ans, cb, inCall, cw, inner, nfk, saved>>

\* The pump takes a job into the window of its rules, once the bodies the
\* log says are over are over. Which bodies have returned the log says too:
\* when a body returns against a pass is the code's microtasks, not a step
\* of the model.
DoWindow ==
  /\ inCall = 0 /\ phase # "call" /\ cb = "none"
  /\ Finished = Elems(e.done)
  /\ Step /\ win' = e.job /\ Head(pass) = e.core
  /\ i' = i + 1 /\ ans' = e.answer /\ cb' = "window"
  /\ back' = Elems(e.back)
  /\ UNCHANGED <<ended, phase, inCall, cw, inner, nfk, saved>>

DoStart ==
  /\ inCall = 0 /\ cb = "window" /\ ans = TRUE
  /\ Decide /\ win = e.job /\ st'[e.job] = "running"
  /\ i' = i + 1 /\ ans' = "none" /\ cb' = "none"
  /\ UNCHANGED <<ended, back, phase, inCall, cw, inner, nfk, saved>>

\* A line is the model's empty step of its core. After a close that
\* cancels the model ends the pass without one, and a line there is
\* never explained.
DoSaid ==
  /\ inCall = 0 /\ phase # "call" /\ cb = "none"
  /\ Finished = Elems(e.done)
  /\ Step /\ said' /\ Head(pass) = e.core
  /\ i' = i + 1 /\ cb' = "said" /\ back' = Elems(e.back)
  /\ UNCHANGED <<ended, phase, ans, inCall, cw, inner, nfk, saved>>

\* The next event of the log; one with no case here is never explained.
Event ==
  /\ i < Len(Log)
  /\ CASE e.do = "end" -> DoEnd
       [] e.do \in {"enqueue", "add", "cancel", "cancelAll", "close",
                    "keep"} -> DoCall \/ DoNested
       [] e.do = "ret" -> DoRet
       [] e.do \in CallWins -> DoWin
       [] e.do \in {"flush", "elapse"} -> DoRun
       [] e.do = "quiet" -> DoQuiet
       [] e.do = "window" -> DoWindow
       [] e.do = "start" -> DoStart
       [] e.do = "said" -> DoSaid
       [] OTHER -> FALSE

\* The next event is a window of the call under way or its `ret`: the moves
\* of the call may come first, never past a window the model must explain.
CallNext == i < Len(Log) /\ e.do \in CallWins \cup {"ret"} /\ wq = <<>>

\* What runs without an event of its own. In a call: a move of its frame or
\* the cancel of a job by the rules of a keep; in a call made in a window,
\* its whole frame, or its keep, and the let-go of a restart whose new job
\* it ended. Outside a call, inside a flush or an elapse: the pump, the
\* bodies whose `end` came, the end of a close, and inside an elapse the
\* timers, once nothing else is left; in a callback only its way out.
Inner ==
  CASE inner # 0 ->
         /\ \/ NeedLetGo /\ CallStep
            \/ nfk = "none" /\ frk # "none" /\ (CallStep \/ CallEnd)
            \/ Log[inner].do = "keep" /\ KeepStep(KeepJobs(Log[inner]))
         /\ UNCHANGED trace
    [] inCall # 0 ->
         /\ CallNext
         /\ \/ CallStep
            \/ CallEnd
            \/ Log[inCall].do = "keep" /\ KeepStep(KeepJobs(Log[inCall]))
         /\ UNCHANGED trace
    [] phase = "call" -> FALSE
    [] cb = "none" ->
         /\ \/ PassStart
            \/ Step /\ win' = "none"
            \/ LineSaid
            \/ \E j \in ended : BodyEnd(j)
            \/ FinishClose
            \/ phase = "elapse" /\ Settled
               /\ \E j \in JOBS : DebounceFires(j)
            \/ phase = "elapse" /\ Settled
               /\ \E a \in ACCS : ThrottleFires(a)
         /\ UNCHANGED trace
    [] cb = "window" ->
         /\ \/ ans = FALSE /\ Decide /\ st'[win] = "done"
            \/ WindowEnded
         /\ ans' = "none" /\ cb' = "none"
         /\ UNCHANGED <<i, ended, back, phase, inCall, cw, inner, nfk, saved>>
    [] OTHER ->
         /\ LineSaid
         /\ cb' = "none"
         /\ UNCHANGED <<i, ended, back, phase, ans, inCall, cw, inner, nfk,
                        saved>>

-----------------------------------------------------------------------------
\* Register 1 needs a value before Reach reads it.
TraceInit ==
  /\ Init
  /\ af = LogAccs
  /\ i = 0 /\ ended = {} /\ back = {} /\ phase = "call"
  /\ ans = "none" /\ cb = "none"
  /\ inCall = 0 /\ cw = "none" /\ inner = 0 /\ nfk = "none" /\ saved = <<>>
  /\ TLCSet(1, 0)

TraceNext == Event \/ Inner

\* Broken once the last event is explained: the log is passed.
Unfinished == i < Len(Log)

\* Prints every new farthest event; the runner takes the greatest.
Reach == IF i > TLCGet(1) THEN TLCSet(1, i) /\ PrintT(<<"reached", i>>)
         ELSE TRUE
=============================================================================

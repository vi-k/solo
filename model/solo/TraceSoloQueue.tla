--------------------------- MODULE TraceSoloQueue ---------------------------
(* A log of the real SoloLanes against the model: TLC looks for a behaviour
   of SoloQueue that goes through the log event by event. The calls of the
   log and the moves of the pump it saw are steps of the model; the moves
   it did not see TLC finds itself. After an event that carries a snapshot
   the model shows what the code showed. The log is passed once the model
   explained its last event: the invariant Unfinished breaks there.

   The runner writes the module TraceLog next to this one: Log, the events
   of the log, and LogAccs, its accumulators. Every value of a log is a
   string, NOKEY is the string "nokey" among them.                         *)
EXTENDS SoloQueue, TraceLog

VARIABLES
  i,      \* the events of the log explained so far
  ended,  \* the jobs whose `end` came: their bodies may end now
  back,   \* the jobs of `ended` whose body has returned before they are
          \* over: their rules cancel them no more
  phase,  \* "call", or "flush" or "elapse" until its `quiet`
  kept,   \* the targets of the `keep` under way already taken
  ans,    \* the answer of the rules in the window: "none", TRUE, FALSE
  cb      \* the callback of the caller under way: "none", "window", "said"

trace == <<i, ended, back, phase, kept, ans, cb>>

\* The event to explain next.
e == Log[i + 1]
Has(f) == f \in DOMAIN e
Elems(s) == {s[n] : n \in DOMAIN s}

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

\* A call of the test, or one nested in the callback it names.
Call == IF Has("in") THEN phase # "call" /\ cb = e.in
        ELSE phase = "call" /\ cb = "none"

\* The event is explained, and every other variable of the check stays.
Explained == i' = i + 1 /\ UNCHANGED <<ended, back, phase, kept, ans, cb>>

Stop == cl \in {"open", "draining"} /\ StopWork

-----------------------------------------------------------------------------
\* enqueue: the core, key, policy, cancellable and place of the log; the
\* job it returns is the one queued, or for a refused duplicate the live
\* job of the key.
DoEnqueue ==
  LET j == e.job IN
  /\ Call
  /\ Enqueue(j)
  /\ co'[j] = e.core /\ ky'[j] = e.key /\ pl'[j] = e.pol /\ cn'[j] = e.cn
  /\ st'[j] = "queued" => pos'[j] = (IF e.first THEN lo - 1 ELSE hi + 1)
  /\ IF rs'[j] = "dup"
     THEN /\ e.ret # j /\ co[e.ret] = e.core /\ ky[e.ret] = e.key
          /\ GoingOn(e.ret)
     ELSE e.ret = j
  /\ SnapAfter(e.snap)
  /\ Explained

\* add: a new group, an event joined to the group the log names, or an event
\* refused after a close, a refused job of the accumulator's core and key.
DoAdd ==
  LET a == e.acc IN
  /\ Call
  /\ CASE e.got = "new" -> AddNew(e.job, a)
       [] e.got = "merge" ->
            Merge(a) /\ (CHOOSE y \in Candidates(a) : TRUE) = e.group
       [] OTHER ->
            LET j == e.job IN
            /\ Enqueue(j)
            /\ co'[j] = af[a].core /\ ky'[j] = af[a].key
            /\ cn'[j] = af[a].cn /\ pl'[j] = "seq" /\ st'[j] = "done"
  /\ SnapAfter(e.snap)
  /\ Explained

\* A call the model has no move for changes nothing; the snapshot says
\* whether it should have.
DoCancel ==
  /\ Call
  /\ IF ENABLED CancelJob(e.job) THEN CancelJob(e.job) ELSE UNCHANGED vars
  /\ SnapAfter(e.snap)
  /\ Explained

\* `force` comes from the log: the model must not pick the one that moves.
DoCancelAll ==
  /\ Call
  /\ IF ENABLED CancelAllWith(e.force)
     THEN CancelAllWith(e.force)
     ELSE UNCHANGED vars
  /\ SnapAfter(e.snap)
  /\ Explained

DoClose ==
  /\ Call
  /\ IF e.mode = "drain"
     THEN IF ENABLED Drain THEN Drain ELSE UNCHANGED vars
     ELSE IF ENABLED Stop THEN Stop ELSE UNCHANGED vars
  /\ SnapAfter(e.snap)
  /\ Explained

\* keep: the doomed job or the doomed accumulator, and the running jobs it
\* names, checked against the model before the first of them; then one
\* step for each of them, the snapshot after the last. A job whose body has
\* returned takes no step: the code asks its rules no more.
KeepJobs == Elems(e.jobs)
KeepEntry ==
  /\ cl # "closed"
  /\ IF Has("acc")
     THEN KeepJobs = {y \in JOBS : ac[y] = e.acc /\ st[y] = "running"}
     ELSE /\ KeepJobs = {e.job}
          /\ ac[e.job] = "none" /\ st[e.job] = "running"

DoKeep ==
  /\ Call
  /\ kept = {} => KeepEntry
  /\ IF KeepJobs = {}
     THEN UNCHANGED vars /\ SnapAfter(e.snap) /\ Explained
     ELSE \E j \in KeepJobs \ kept :
            LET nk == kept \cup {j} IN
            /\ IF j \notin back /\ ENABLED RuleCancel(j)
               THEN RuleCancel(j) ELSE UNCHANGED vars
            /\ IF nk = KeepJobs
               THEN /\ SnapAfter(e.snap)
                    /\ i' = i + 1 /\ kept' = {}
                    /\ UNCHANGED <<ended, back, phase, ans, cb>>
               ELSE /\ i' = i /\ kept' = nk
                    /\ UNCHANGED <<ended, back, phase, ans, cb>>

\* end: a body that started may end from now on, once.
DoEnd ==
  /\ Call
  /\ st[e.job] = "running" /\ e.job \notin ended
  /\ UNCHANGED vars
  /\ i' = i + 1 /\ ended' = ended \cup {e.job}
  /\ UNCHANGED <<back, phase, kept, ans, cb>>

\* flush and elapse: the microtasks and the timers run until `quiet`.
DoRun ==
  /\ Call
  /\ UNCHANGED vars
  /\ i' = i + 1 /\ phase' = e.do
  /\ UNCHANGED <<ended, back, kept, ans, cb>>

DoQuiet ==
  /\ phase # "call" /\ cb = "none" /\ Settled
  /\ UNCHANGED vars
  /\ SnapAfter(e.snap)
  /\ i' = i + 1 /\ phase' = "call"
  /\ UNCHANGED <<ended, back, kept, ans, cb>>

\* The pump takes a job into the window of its rules, once the bodies the
\* log says are over are over.
DoWindow ==
  /\ phase # "call" /\ cb = "none" /\ Finished = Elems(e.done)
  /\ Step /\ win' = e.job /\ Head(pass) = e.core
  /\ i' = i + 1 /\ ans' = e.answer /\ cb' = "window"
  /\ UNCHANGED <<ended, back, phase, kept>>

DoStart ==
  /\ cb = "window" /\ ans = TRUE
  /\ Decide /\ win = e.job /\ st'[e.job] = "running"
  /\ i' = i + 1 /\ ans' = "none" /\ cb' = "none"
  /\ UNCHANGED <<ended, back, phase, kept>>

\* A checked line is the model's empty step of its core; an unchecked one,
\* said after a close that cancels, pins nothing.
DoSaid ==
  IF e.checked
  THEN /\ phase # "call" /\ cb = "none" /\ Finished = Elems(e.done)
       /\ Step /\ said' /\ Head(pass) = e.core
       /\ i' = i + 1 /\ cb' = "said"
       /\ UNCHANGED <<ended, back, phase, kept, ans>>
  ELSE /\ phase # "call" /\ cb = "none" /\ cl \in {"cancelling", "closed"}
       /\ UNCHANGED vars
       /\ Explained

\* The next event of the log; one with no case here is never explained.
Event ==
  /\ i < Len(Log)
  /\ e.do = "keep" \/ kept = {}
  /\ CASE e.do = "enqueue" -> DoEnqueue
       [] e.do = "add" -> DoAdd
       [] e.do = "cancel" -> DoCancel
       [] e.do = "cancelAll" -> DoCancelAll
       [] e.do = "close" -> DoClose
       [] e.do = "keep" -> DoKeep
       [] e.do = "end" -> DoEnd
       [] e.do \in {"flush", "elapse"} -> DoRun
       [] e.do = "quiet" -> DoQuiet
       [] e.do = "window" -> DoWindow
       [] e.do = "start" -> DoStart
       [] e.do = "said" -> DoSaid
       [] OTHER -> FALSE

\* The body of a job whose `end` came returns, and the job is not over yet:
\* the code finishes it a few microtasks later, and a pass may run in
\* between. Nothing of the model moves; BodyEnd may come without it.
BodyBack ==
  /\ \E j \in ended \ back :
       /\ st[j] = "running" /\ pass = <<>>
       /\ back' = back \cup {j}
  /\ UNCHANGED vars
  /\ UNCHANGED <<i, ended, phase, kept, ans, cb>>

\* What runs inside a flush or an elapse without an event of its own: the
\* pump, the bodies whose `end` came, the end of a close, and inside an
\* elapse the timers, once nothing else is left; in a callback only its
\* way out.
Inner ==
  /\ phase # "call" /\ kept = {}
  /\ CASE cb = "none" ->
            \/ /\ \/ PassStart
                  \/ Step /\ win' = "none"
                  \/ LineSaid
                  \/ \E j \in ended : BodyEnd(j)
                  \/ FinishClose
                  \/ phase = "elapse" /\ Settled
                     /\ \E j \in JOBS : DebounceFires(j)
                  \/ phase = "elapse" /\ Settled
                     /\ \E a \in ACCS : ThrottleFires(a)
               /\ UNCHANGED trace
            \/ BodyBack
       [] cb = "window" ->
            /\ \/ ans = FALSE /\ Decide /\ st'[win] = "done"
               \/ WindowEnded
            /\ ans' = "none" /\ cb' = "none"
            /\ UNCHANGED <<i, ended, back, phase, kept>>
       [] OTHER ->
            /\ LineSaid
            /\ cb' = "none"
            /\ UNCHANGED <<i, ended, back, phase, kept, ans>>

-----------------------------------------------------------------------------
\* Register 1 needs a value before Reach reads it.
TraceInit ==
  /\ Init
  /\ af = LogAccs
  /\ i = 0 /\ ended = {} /\ back = {} /\ phase = "call" /\ kept = {}
  /\ ans = "none" /\ cb = "none"
  /\ TLCSet(1, 0)

TraceNext == Event \/ Inner

\* Broken once the last event is explained: the log is passed.
Unfinished == i < Len(Log)

\* Prints every new farthest event; the runner takes the greatest.
Reach == IF i > TLCGet(1) THEN TLCSet(1, i) /\ PrintT(<<"reached", i>>)
         ELSE TRUE
=============================================================================

---- MODULE TwoPhase ----
EXTENDS Naturals, FiniteSets
CONSTANTS Participants
VARIABLES coord, members, messages

Init ==
  /\ coord = [phase |-> "vote", decision |-> "none", acks |-> {}]
  /\ members = [p \in Participants |-> [vote |-> "none", outcome |-> "none"]]
  /\ messages = {}

Vote(p, value) ==
  /\ coord.phase = "vote"
  /\ members[p].vote = "none"
  /\ value \in {"yes", "no"}
  /\ members' = [
       q \in Participants |->
         IF q = p THEN [vote |-> value, outcome |-> "none"]
         ELSE members[q]]
  /\ coord' = coord
  /\ messages' = messages

Decide ==
  /\ coord.phase = "vote"
  /\ \A p \in Participants: members[p].vote /= "none"
  /\ coord' = [
       phase |-> "decided",
       decision |-> IF \A p \in Participants: members[p].vote = "yes" THEN "commit" ELSE "abort",
       acks |-> {}]
  /\ members' = members
  /\ messages' = messages

Send(p) ==
  /\ coord.phase = "decided"
  /\ \A m \in messages: m.to /= p
  /\ messages' = messages \cup {[kind |-> coord.decision, to |-> p]}
  /\ coord' = coord
  /\ members' = members

Deliver(p) ==
  /\ members[p].outcome = "none"
  /\ \E m \in messages:
       /\ m.to = p
       /\ messages' = messages \ {m}
       /\ members' = [
            q \in Participants |->
              IF q = p THEN [vote |-> members[q].vote, outcome |-> m.kind]
              ELSE members[q]]
  /\ coord' = coord

Ack(p) ==
  /\ coord.phase = "decided"
  /\ members[p].outcome /= "none"
  /\ p \notin coord.acks
  /\ coord' = [coord EXCEPT !.acks = coord.acks \cup {p}]
  /\ members' = members
  /\ messages' = messages

Finish ==
  /\ coord.phase = "decided"
  /\ coord.acks = Participants
  /\ coord' = [coord EXCEPT !.phase = "done"]
  /\ members' = members
  /\ messages' = messages

Done ==
  /\ coord.phase = "done"
  /\ coord' = coord
  /\ members' = members
  /\ messages' = messages

Next ==
  \/ Done
  \/ \E p \in Participants, v \in {"yes", "no"}: Vote(p, v)
  \/ Decide
  \/ \E p \in Participants: Send(p)
  \/ \E p \in Participants: Deliver(p)
  \/ \E p \in Participants: Ack(p)
  \/ Finish

Consistent ==
  \A p \in Participants:
    members[p].outcome /= "none" =>
      \A q \in Participants:
        members[q].outcome /= "none" => members[q].outcome = members[p].outcome

====

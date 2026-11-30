# Controlled SAP LUW & Transactional Contracts — the save phase you cannot leave, the `COMMIT WORK` whose legality depends on who you are, and the checks that are switched off in the system that needs them most

The SAP LUW is the oldest contract in ABAP and, until recently, the only one with
no enforcement. You were told to bundle your database changes and commit once; if
you wrote `UPDATE` in the middle of a dialog step instead, nothing complained. The
**controlled SAP LUW** is the enforcement that was missing. It adds two named
**transactional phases** and a set of rules about what may happen in each, and then
— in some systems — turns a violation into a short dump.

The phase is a property of the *runtime*, not of your source code:

> "Specifies the concrete phase of a transaction. It is either the modify or the
> save transactional phase. They are set either implicitly, as in the case of, for
> example, RAP handler and saver methods, or explicitly using the static methods of
> class `CL_ABAP_TX`."
> — [ABAP keyword documentation, *transactional phase*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTR_PHASE_GLOSRY.html)

Two things follow from that sentence, and they are the reason this note exists.

First, **this is not a RAP feature.** The documentation says so in one flat line:
"The classifications have no dependency on RAP." `CL_ABAP_TX` is callable from an
ordinary report. If you work in a brownfield estate and have filed the controlled
SAP LUW under *things the RAP people worry about*, the phases are still there, the
rules still apply to your code the moment something upstream sets a phase, and the
released APIs you call are already tagged.

Second, **the same statement is legal or illegal depending on state you cannot see
at the call site.** There is no addition to write, no syntax check to read, no
`sy-subrc`. A method that works when you call it from your report dumps when the
same method is called from a RAP saver, and the diff is empty.

What bites, in rough order of cost:

- the **save phase is a one-way door** whose scope is the whole internal session —
  one library call can poison every statement that runs after it (section 1);
- the restriction table **does not answer the question by phase alone**: the
  `COMMIT WORK` row reads `X/-` in *both* columns, because legality depends on
  whether you are the transaction owner (section 3);
- **`sRFC`/`aRFC` and `bgRFC` are exact inverses** — modify-only and save-only — so
  the usual *move it to background RFC* refactor flips which phase is legal
  (section 5);
- `WRITE`, `MESSAGE` without `INTO` and `RAISE EXCEPTION` are **banned in both
  phases**, which quietly removes your error-handling idiom (section 7);
- `IF_ABAP_TX_SAVE` — the classification that *allows* database writes — **forbids
  authorization checks and implicit commits**, so you cannot authorize or call HTTP
  where you persist (sections 9 and 10);
- and the checks are **off by default** in exactly the classic systems where the
  bugs live (section 12).

---

## 1. `cl_abap_tx=>save( )` is a one-way door, and it latches the whole session

There are two methods. `MODIFY` is reversible in the useful direction:

> "Activates the modify transactional phase."
> "Once the modify phase is activated, you can switch to the save phase by
> explicitly activating it."

`SAVE` is not:

> "Activates the save transactional phase."
> "Once the save phase is activated, you cannot switch to the modify phase by
> explicitly activating it."

Read as an API that is the whole story, and it sounds reasonable: a transaction
moves forward, you do not go back to editing after you have begun persisting. The
part that costs money is the *scope*:

> "The scope of the save transactional phase extends to the end of the internal
> session. Other than ending the internal session, there is no way to reset the
> transactional phase."
> — [ABAP keyword documentation, *CL_ABAP_TX*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPRAP_CL_ABAP_TX.html)

So this is not a block-scoped switch, not a `TRY`-scoped one, and there is no
`cl_abap_tx=>reset( )`. It is a latch on the internal session. The failure shape:

```abap
" A utility method somebody wrote to make their own writes legal.
METHOD persist_header.
  cl_abap_tx=>save( ).                  " <-- latches the SESSION, not this method
  INSERT zmy_header FROM @ms_header.
ENDMETHOD.
```

Every statement that runs after `persist_header( )` returns — in the caller, in the
caller's caller, in anything else reached from the same internal session — is now
being judged against the **save** contract. Code that was correct before the call
is still correct source, and is now a violation. Nothing in `persist_header`'s
signature says this happened.

The guard rails are structural rather than technical: call `cl_abap_tx=>save( )`
only from the component that owns the transaction, as late as possible, and never
inside a utility that something else calls. If you need a phase for the duration of
one call and then want it gone, the only documented reset is ending the internal
session — which in practice means letting the framework that set the phase also
unset it, i.e. not setting it yourself at all. For RAP that is the normal case:

> "RAP saver methods and RAP handler methods implicitly have a transactional
> contract assigned which is checked for violations of transactional consistency.
> Therefore, the explicit activation of the transactional phases is usually not
> needed."

---

## 2. `save( )` triggers the RAP save sequence — and does not commit

If you are the transaction owner, `cl_abap_tx=>save( )` is not a passive mode
switch. It runs the save sequence:

> "When the transaction owner calls the method, the RAP save sequence is triggered,
> but without a final commit even if changes to a RAP business object have been
> performed."

That is a sentence worth reading twice. The method named `save` performs the save
sequence and **does not persist**. Validations run, `finalize` and
`check_before_save` run, the late save runs — and then nothing is committed. If you
have been treating `cl_abap_tx=>save( )` as *and now write it*, you have a
transaction that does all the work and keeps none of it.

Because the save sequence actually executes, it can also *fail*, which is why the
documentation attaches a recommendation most people never see:

> "In a RAP transaction, if the transaction owner, such as an ABAP program, starts
> the save phase without a `COMMIT ENTITIES` statement to initiate the RAP save
> sequence, it is recommended that you include the `cl_abap_tx=>save( ).` call
> within a `TRY` block to catch `CX_ABAP_BEHV_SAVE_FAILED`."

> "This exception occurs if saving fails during the early or late save phases.
> Catching `CX_ABAP_BEHV_SAVE_FAILED` gives access to attributes like
> `FAILED_ENTITIES` and `REPORTED_ENTITIES`, which list entries added to the RAP
> response parameters."

So a bare `cl_abap_tx=>save( ).` with no `TRY` is a documented short-dump risk, not
just a mode change. And the obvious recovery — fix the bad instances, save again —
is explicitly discouraged:

> "It is not recommended that you perform cleanup tasks on the transactional
> buffer - such as correcting failed RAP BO instances and restarting the save -
> especially when raising custom exceptions."

> "Instead, consider logging the errors to an application log."

With the matching catch: if you do raise a custom exception after corrective work,
"If corrective tasks are performed for another save, no persistence occurs due to
an implicit rollback when raising the custom exception." The corrective save is
thrown away by the exception you raise to report it.

See [Application Log](../Application%20Log#readme) for the logging half of that
advice, and [RAP Determinations & Validations](../RAP%20Determinations%20and%20Validations#readme)
for what actually runs inside the save sequence.

---

## 3. The restriction table does not answer by phase. Read the owner column.

[Restrictions in Transactional Phases](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINVALID_STMTS_IN_TX.html)
is a two-column table — modify, save — and the single most important row refuses to
use the columns. For `COMMIT WORK` and `ROLLBACK WORK` both cells read `X/-`, with
this note:

> "When a transactional phase has been explicitly set by methods of the
> `CL_ABAP_TX` class, the transaction owner is allowed to execute a commit or
> rollback statement. In the contexts of RAP (that is, where RAP is the transaction
> owner, for example, in handler and saver methods), local consumption of RAP
> business events, bgPF, and classified APIs, commit or rollback statements are not
> allowed."

Legality is therefore a property of **who you are**, not of which phase you are in:

> "The transaction owner is the leading application and is responsible for
> orchestrating the transaction. It is also responsible for triggering commit and
> rollback commands."
> — [ABAP keyword documentation, *transaction owner*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTRANSACTION_OWNER_GLOSRY.html)

One owner per transaction, and it is whoever set the phase. Concretely: a
`COMMIT WORK` in a report that called `cl_abap_tx=>modify( )` itself is fine. The
*identical* `COMMIT WORK`, in a method that the report calls, becomes a violation
the moment that method is given a classification — because a classified API is not
the owner. This is the mechanism behind the standard advice that legacy code
*works until you wrap it in an API*, and it is why the fix is never to add an
addition to the statement; it is to delete the statement and let the owner commit.

Note also what is *not* in that row: it says nothing about implicit database
commits. Those are governed separately and inconsistently — see section 10.

---

## 4. The documented escape hatch: secondary connections

The one row in the table that reads `X` in both phases:

| Operation | modify | save |
|---|---|---|
| Database commits using secondary connections | X | X |

> "Secondary connections are allowed for infrastructure purposes, for example. They
> can be used to store data that is not part of the main transaction, such as
> application logs, traces, or number ranges."

This is the sanctioned way to write something that must survive even if the
business transaction rolls back, and the three examples are precisely the three
things people get wrong. A number assigned from a number range must not be given
back when the document fails — that is why number ranges run on their own
connection and why gaps are normal rather than a bug. See
[Number Ranges](../Number%20Ranges#readme) for the buffering mechanics and
[Application Log](../Application%20Log#readme) for the log side.

The flip side of the same row, one line down:

| Database commits using the standard connection | X | - |

An explicit commit on the standard connection is allowed in modify and forbidden in
save, which reads backwards until you remember that the save phase is *inside*
somebody else's LUW: the owner commits at the end, and anyone committing earlier
has split one transaction into two.

---

## 5. `sRFC`/`aRFC` and `bgRFC` are exact inverses

| Operation | modify | save |
|---|---|---|
| `sRFC` (`CALL FUNCTION ... DESTINATION`), `aRFC` (`CALL FUNCTION ... STARTING NEW TASK`) | X | - |
| `bgRFC` (`CALL FUNCTION ... IN BACKGROUND UNIT`) | - | X |
| `tRFC`, `qRFC` (`CALL FUNCTION ... IN BACKGROUND TASK`) | - | - |

Synchronous and asynchronous RFC are allowed **only** in modify; background RFC is
allowed **only** in save. The usual modernisation — *this synchronous call is
making the dialog slow, move it to a background unit* — therefore moves a statement
out of the only phase where its old form was legal and into the only phase where
its new form is. If you make that change without also moving the call site, you
trade one violation for another.

The reasoning given for allowing sRFC/aRFC in modify is unusually candid about what
it is not promising:

> "Allowed in phases other than the save transactional phase, e.g. for the purpose
> of parallelization within the application. It is up to the application to ensure
> consistency, e.g. to ensure read-only access, to handle a potential two-phase
> commit, or to provide a proper error handling."

So the permission is a permission to parallelise reads, not an endorsement of
remote writes. And `tRFC`/`qRFC` are `-` in both columns with the one-word
justification "Obsolete technologies." — the controlled SAP LUW has no legal phase
for them at all. See [RFC Calls](../RFC%20Calls#readme) and
[bgRFC](../bgRFC#readme).

---

## 6. Update function modules: save-only, and there is no undo

| Operation | modify | save |
|---|---|---|
| Database modifications | - | X |
| Update function module `CALL FUNCTION ... IN UPDATE TASK` | - | X |
| `PERFORM ON COMMIT`, `PERFORM ON ROLLBACK` | (X) | X |

Database modifications are save-only, for the reason the SAP LUW has always had:

> "Only allowed in the late save phase because the data being processed is always
> potentially inconsistent. Database changes in other phases would result in
> multiple database transactions instead of one transaction, which would disrupt
> the SAP LUW."

But `CALL FUNCTION ... IN UPDATE TASK` does not touch the database — it *registers*
a function module for later. Why is registration restricted? Two reasons, and the
second is the one worth memorising:

> "Can be used to ensure that there is only one database transaction. In addition,
> registering function modules for update tasks at stages other than the save
> transactional phase would interfere with RAP draft scenarios, for example, where
> data is stored in draft tables. There is no way to unregister function modules
> once they have been registered."

Registering in the modify phase means that every draft save — every keystroke-level
persist into the draft table — queues real update modules that cannot be taken back
out. That is the whole bug in one sentence, and it explains why draft-enabled
scenarios are where legacy `IN UPDATE TASK` code fails first. See
[Update Task](../Update%20Task#readme) and
[RAP Draft Handling](../RAP%20Draft%20Handling#readme).

`PERFORM ON COMMIT` gets the only parenthesised cell in the entire table, `(X)`:

> "Basically possible in all phases, but should be reserved for the save phase."

and then a note that is really a verdict on the statement rather than on the phase:

> "Used in RAP, the use of these statements indicates improper integration. It is
> especially important to check draft scenarios when calling legacy code and using
> these statements. Instead, ABAP EML or procedure calls that do not include a
> COMMIT WORK should be used."

`(X)` means tolerated, not supported. Treat it as save-only and treat its presence
in a RAP call stack as a finding. See
[Commit Work Events](../Commit%20Work%20Events#readme).

---

## 7. `WRITE`, `MESSAGE` and `RAISE EXCEPTION` are illegal in *both* phases

| Operation | modify | save |
|---|---|---|
| Dynpro processing: `SET SCREEN`, `CALL SCREEN`, `LEAVE SCREEN`, `CALL DIALOG`, `SUPPRESS DIALOG`, `MESSAGE` without `INTO`, `WRITE`, `STOP` | - | - |
| Transaction processing: `CALL TRANSACTION`, `LEAVE TRANSACTION` | - | - |
| `RAISE EXCEPTION` | - | - |
| `SUBMIT ...` | - | - |

Four rows with no legal phase at all. The dynpro row carries
"Not allowed in transactional contexts. Results in a runtime error." and the
transaction row "Not allowed, so that the (unwanted) integration of other LUWs is
prevented." Those are expected — a transactional context has no screen and must not
adopt another LUW.

The row that changes how you write code is `RAISE EXCEPTION`:

> "It is not allowed to leave a transaction this way."

Raising a class-based exception is the normal ABAP way to abort an operation, and
inside a transactional phase it is a contract violation — because the exception
unwinds past the code that was supposed to finish or roll back the transaction. The
replacement is the RAP `failed`/`reported` response tables, which is why those
exist in a language that already has exceptions. Three consequences:

- a `TRY ... CATCH` wrapper around a transactional call is **not** sufficient; the
  `RAISE` itself is the violation, regardless of who catches it;
- the one documented exemption is narrow: "Generally, exceptions must not leave RAP
  handler methods, except for RAP event handler methods.", and even there only
  "Only exceptions inheriting from `CX_ABAP_BEHV_EVENT_HDLR_ERROR` may leave RAP
  event handler method implementations.";
- and `WRITE` being banned means **every runnable demo in this repo**, including
  this folder's own, is structurally incompatible with a set transactional phase.
  That is not a flaw in the demos; it is the same cut documented in
  [ABAP Language Versions](../ABAP%20Language%20Versions#readme), arriving by a
  second route.

`SUBMIT` deserves its own warning because its note documents a *hole* rather than a
rule:

> "Not allowed in transactional contexts. Results in a syntax or runtime error."
> "`SUBMIT ... AND RETURN` does not currently return an error, but it leads to
> potentially unwanted screen processing, and because of the missing return channel,
> there is no proper error handling."

The phrase "does not currently return an error" is not permission. It is a
statement that the check is missing today, with two named reasons why the code is
wrong anyway. Do not build on it. See [Program Calls](../Program%20Calls#readme).

---

## 8. Classifications: `tx_contract` is a magic name, and the type is an enum

Phases constrain *your* code. Classifications constrain the *APIs you call* — and,
if you are the provider, what your own implementation may do:

> "This affects both a consumer and a provider of such an API. A consumer is not
> allowed to use classified APIs in certain contexts. Likewise, a provider is not
> allowed to use certain operations in its implementations. Violations of the
> transactional consistency are either logged or result in a runtime error."
> — [ABAP keyword documentation, *API Classifications*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPAPI_CLASSIFICATION.html)

The declaration mechanism is unusual enough that it is easy to miss when reading
somebody else's class. It is not an addition, not a decorator, not an annotation —
it is a **structured type with a reserved name**:

> "The structured type `tx_contract` contains components whose names are the names
> of those methods that are to be classified. `tx_contract` is a predefined name."
> "When used as shown below, the ABAP compiler interprets the methods as
> classified."

```abap
TYPES: BEGIN OF tx_contract,
         method_a TYPE if_abap_tx_read=>ty,
         method_b TYPE if_abap_tx_modify=>ty,
       END OF tx_contract.
```

Three practical notes on that snippet:

- the component name must equal the method name. Rename a method and the
  classification silently stops applying — the structure still compiles, it just
  now describes a method that no longer exists. There is no *unknown method*
  error, because `tx_contract` is a type, not a declaration list.
- the component type is `=>ty`, an **enumerated type** inside each `IF_ABAP_TX_*`
  interface. A transactional contract is literally an enum constant, which brings
  the whole enum ruleset with it — see
  [Enumerated Types](../Enumerated%20Types#readme).
- where you put it is not where you would look:

> "The classifications are typically included as type definitions in interfaces,
> classes (in a local class include for all public and protected methods) and
> function modules (in the top include of the function group)."

For a class that is the **CCDEF include** — the *Class-Relevant Local Types* tab in
ADT, which is not shown on the class's main source page. So a method can be
classified without one character of evidence in the source you are reading. For
function modules it is the function group's top include, which is the same place
the global data lives that makes function groups stateful
([Function Modules](../Function%20Modules#readme)).

---

## 9. The six contracts, and the two surprises in the table

> "The following transactional contracts are available, each of which specifies
> restrictions to ensure transactional consistency: `SAVE`, `MODIFY`,
> `FUNCTIONAL`, `SURFACE`, `READ`, `COMPLETE`. The `SAVE` and `MODIFY` contracts
> are implicitly enabled in both transactional phases."
> — [ABAP keyword documentation, *transactional contract*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTRANSACTIONAL_CONTRACT_GLOSRY.html)

They are *not* a simple ladder — the restrictions overlap rather than nest, and the
consumer-side column below is only filled in where the documentation states it:

| Classification | Callable by a consumer in | Provider may notably **not** |
|---|---|---|
| `IF_ABAP_TX_SURFACE` | anywhere **except** RAP BO implementations and other classified APIs | `PERFORM ON COMMIT`, EML in local mode |
| `IF_ABAP_TX_COMPLETE` | outside any transactional contract only | commit/rollback statements, EML in local mode |
| `IF_ABAP_TX_MODIFY` | modify phase | DB modifications, update FMs, remote FMs, commits |
| `IF_ABAP_TX_READ` | modify phase | locks, EML modify requests, explicit DB commits |
| `IF_ABAP_TX_FUNCTIONAL` | not restricted by the doc | locks, **authorization checks**, EML of any kind |
| `IF_ABAP_TX_SAVE` | save phase | **authorization checks**, commits, EML modify requests (locks *are* allowed) |

**Surprise one: `IF_ABAP_TX_SAVE` forbids authorization checks.** The classification
for code that writes to the database is the classification that may not call
`AUTHORITY-CHECK`. `READ` and `MODIFY` both list authorization checks as allowed;
`SAVE` and `FUNCTIONAL` list them as not allowed. The design intent is clear once
stated — by the time you are persisting, the decision to allow the operation was
already taken, and re-deciding it mid-save means a half-written transaction — but
it inverts the instinct to check permissions as close to the write as possible.
This is the same constraint arriving from a different direction as the
authorization rule in
[RAP Determinations & Validations](../RAP%20Determinations%20and%20Validations#readme);
see [Authorization Checks](../Authorization%20Checks#readme) for the statement
itself.

**Surprise two: `IF_ABAP_TX_FUNCTIONAL` is far more restrictive than *read-only*.**

> "Since such an API should have the character of a pure function, that is, it
> should only compute a mapping between its input and output parameters, the
> implementation scope for a provider of the API is very restricted."

Allowed: ABAP SQL `SELECT`, and calling other `IF_ABAP_TX_FUNCTIONAL` APIs. That is
the entire list. No EML — not even a read. No locks, no authorization checks, no
calls to `READ`-classified APIs. A *harmless getter* that happens to call an EML
read request cannot be classified `FUNCTIONAL`, and the `READ` contract exists
precisely to cover that case:

> "A consumer can call an API with this classification in the modify transactional
> phase. Permitted operations for a provider of the API include read requests."

`SURFACE` is the outermost ring and the easiest to misuse:

> "A consumer cannot call an API with this classification from RAP BO
> implementations and from APIs with the other classifications. There are no
> restrictions for an API provider."

No restrictions on the *provider* — it may commit, write, call update modules, call
anything. The restriction is entirely on the caller: "Not to be called in behavior
implementations." Classify your own entry-point service this way and you have
declared that nothing transactional may ever call it.

---

## 10. Implicit database commits are governed per contract, and the rules disagree

This is the subtlest column in the table and the one that produces the most
confusing dumps, because an implicit commit is not a statement you wrote.

| Contract | implicit DB commit | explicit DB commit |
|---|---|---|
| `IF_ABAP_TX_READ` | allowed | not allowed |
| `IF_ABAP_TX_MODIFY` | allowed | not allowed |
| `IF_ABAP_TX_COMPLETE` (modify phase) | allowed | not allowed |
| `IF_ABAP_TX_FUNCTIONAL` | **not allowed** | not allowed |
| `IF_ABAP_TX_SAVE` | **not allowed** | not allowed |

`READ` and `MODIFY` tolerate an implicit commit; `FUNCTIONAL` and `SAVE` do not.
That is the inverse of what the names suggest: the contract that *permits*
database writes is the one that cannot tolerate a work process change, while the
two read-oriented contracts can. The practical consequence: **anything that
triggers a work process change cannot be called in the save phase.** A synchronous HTTP call, an
sRFC, a dialog round trip — each carries an implicit database commit, so each
splits the save into two database transactions. This is why the generic advice
*never call out to another system while saving* is not a style preference but a
contract violation, and why `IF_ABAP_TX_SAVE` and `sRFC` (section 5) are forbidden
in the same phase for the same underlying reason. See
[HTTP Client](../HTTP%20Client#readme).

For the `FUNCTIONAL` case the logic is different and stricter: a pure function must
have no transactional effect whatsoever, and an implicit commit is an effect on
somebody else's LUW.

---

## 11. `IF_ABAP_TX_COMPLETE` is not re-entrant — including with itself

The sixth contract behaves unlike the other five. It does not restrict a phase; it
*creates* one:

> "The call of the classified API is put under transactional control. When called,
> an API with this classification always starts in the modify transactional phase,
> as if the transactional phase had been explicitly set by calling
> `cl_abap_tx=>modify( )`. At any time during its execution, the API can enter the
> save transactional phase by calling `cl_abap_tx=>save( )`. From this point on,
> operations that violate the `SAVE` transactional contract are not allowed. When
> the API is exited, transactional control ends."

Note the last clause — this is the only construct in the feature where the phase
*does* end when the call ends, which makes `IF_ABAP_TX_COMPLETE` the scoped
alternative to the session-wide latch of section 1. In exchange it cannot nest:

> "An API with this classification must not be called from within a transactional
> contract, i.e. ABAP behavior implementations, APIs classified with a
> transactional contract (including `IF_ABAP_TX_COMPLETE` itself) and a
> transactional phase that has been explicitly set (e.g. using
> `cl_abap_tx=>modify( )`)."

The clause to remember is "including `IF_ABAP_TX_COMPLETE` itself". Two
self-contained transactional services, each correct in isolation, cannot call one
another. It is a whole-transaction API, so there is no composing it — which means
the classification belongs on an orchestrator and nowhere else, and promoting a
mid-level helper to `COMPLETE` to *make it safe* breaks every caller that is
already transactional.

---

## 12. Where the checks actually fire — and where they do nothing at all

Everything above is enforcement, and enforcement is conditional. Three cases:

> "In the context of ABAP Cloud, contract violations result in an unconditional
> runtime error. This occurs for all repository objects with ABAP language version
> ABAP for Cloud Development. It also occurs for repository objects of a different
> ABAP language version in an ABAP system configured for ABAP Cloud."

> "In RAP or when locally consuming RAP business events, for example, checks are
> applied automatically. In RAP, if the RAP behavior definition is specified with
> `strict(2)` mode, contract violations result in an unconditional runtime error.
> Without `strict(2)`, violations are logged."

> "In other contexts (for example, non-RAP or non-cloud contexts), the checkpoint
> group `CC_STMT` can be enabled for the checks to be performed, otherwise the
> controlled SAP LUW has no effect. This is particularly relevant for classic
> ABAP."

Read the second clause of the first quote carefully: in a system *configured for
ABAP Cloud*, the hard error applies to repository objects of **a different** ABAP
language version too. Classic code does not get a pass for being classic; it gets a
pass for being in a system that is not configured that way. And because the
language version of an object is usually derived from its package or software
component rather than written in the source
([ABAP Language Versions](../ABAP%20Language%20Versions#readme)), moving a class
between packages can switch the checks from logging to dumping with no code change.

For classic ABAP the practical reading is: **the checks are off**, and
"otherwise the controlled SAP LUW has no effect" is unambiguous. `CC_STMT` is a
checkpoint group, so switching it on is a runtime configuration decision, not a
transport — see [Checkpoints](../Checkpoints#readme). There is one way to get value
from it without turning it on in production at all:

> "ABAP contract checks violations are made visible in unit tests, i.e. the unit
> tests will fail if a contract check violation occurs."

That is the cheapest adoption path in the whole feature: write an ABAP Unit test
that exercises the code path, and contract violations surface as test failures
rather than as production dumps. See [AUnits](../AUnits#readme).

And the detail that tells you how sharp the edge is — SAP's own executable example
for this feature carries this note:

> "The example can only be executed if the checkpoint group `CC_STMT` is not
> active."
> — [ABAP keyword documentation, *CL_ABAP_TX and API Classifications*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCL_ABAP_TX_ABEXA.html)

The demonstration of the controlled SAP LUW cannot run with the controlled SAP LUW
switched on, because it deliberately commits violations in order to show them. Keep
that in mind before switching `CC_STMT` on in a shared sandbox: it is global, and
other people's demo and test programs will start dumping.

---

## 13. Reading the classifications off a class you did not write

Since a classification can live in an include you are not looking at (section 8),
the useful skill is interrogating it. SAP documents a reflective API:

```abap
FINAL(out) = cl_demo_output=>new( ).
cl_abap_behvdescr=>get_contracts(
  EXPORTING name      = 'CL_DEMO_CLASSIFIED_APIS'
            kind      = 'K'
  IMPORTING contracts = DATA(contracts) ).
out->write( contracts ).
out->display( ).
```

`kind = 'K'` selects a class. In ADT the same information is on F2 over the method
name, and the classification types are visible on the *Class-Relevant Local Types*
tab.

The demo in this folder deliberately stops short of calling `GET_CONTRACTS`. The
snippet above is SAP's own, and it works because `cl_demo_output=>write( )` accepts
any type — but the **row type of `CONTRACTS` is not documented on either page cited
here**, so a standalone report cannot declare a receiving variable for it without
guessing, and guessing a structure is exactly what this repo does not do. What the
demo does instead is probe, through RTTI, whether `CL_ABAP_TX`, each of the six
`IF_ABAP_TX_*` interfaces and `CL_ABAP_BEHVDESCR` exist **on your release** — so you
read the feature's availability off your own system rather than off this note. Run
the snippet above in ADT to see the contracts themselves. See
[Dynamic Method Calls](../Dynamic%20Method%20Calls#readme) and
[Runtime Type Services](../Runtime%20Type%20Services#readme).

---

## Quick reference

| Question | Answer |
|---|---|
| How do I set a phase explicitly? | `cl_abap_tx=>modify( )` / `cl_abap_tx=>save( )` |
| How do I get back to modify from save? | You cannot. Scope is the internal session; only ending it resets the phase |
| How do I leave a phase at all? | End the internal session, or use `IF_ABAP_TX_COMPLETE`, which ends control when the API exits |
| Does `cl_abap_tx=>save( )` commit? | No — it triggers the RAP save sequence "without a final commit" |
| Is `COMMIT WORK` allowed in the save phase? | Only for the transaction owner; never in RAP, bgPF or a classified API |
| Where can I commit in any phase? | On a secondary connection — logs, traces, number ranges |
| Which RFC in which phase? | sRFC/aRFC modify-only, bgRFC save-only, tRFC/qRFC never |
| Can I `RAISE EXCEPTION` in a phase? | No, in neither phase. Use RAP `failed`/`reported` |
| Can I `WRITE` or `MESSAGE` in a phase? | No, in neither phase |
| Which contract forbids `AUTHORITY-CHECK`? | `IF_ABAP_TX_SAVE` and `IF_ABAP_TX_FUNCTIONAL` |
| Which contracts tolerate an *implicit* DB commit? | `READ`, `MODIFY`, and `COMPLETE` in its modify phase — not `SAVE`, not `FUNCTIONAL` |
| Where do I declare a classification? | A `tx_contract` structured type; for classes, the CCDEF include |
| Is a violation always a dump? | No — dump in ABAP Cloud and under `strict(2)`; logged in RAP otherwise; nothing at all in classic ABAP unless `CC_STMT` is on |
| Cheapest way to find violations? | Run the code from an ABAP Unit test — contract violations fail the test |
| How do I inspect another class's contracts? | `CL_ABAP_BEHVDESCR=>GET_CONTRACTS`, or F2 in ADT |

---

## Related notes in this repo

- [ABAP EML](../ABAP%20EML#readme) — `COMMIT ENTITIES`, `strict(2)`, and the
  `BEHAVIOR_ILLEGAL_STATEMENT` family of runtime errors
- [RAP Determinations & Validations](../RAP%20Determinations%20and%20Validations#readme)
  — what the save sequence runs, and why a validation cannot check authorization
- [RAP Draft Handling](../RAP%20Draft%20Handling#readme) — the draft tables that
  modify-phase update registration corrupts
- [Update Task](../Update%20Task#readme) — `CALL FUNCTION ... IN UPDATE TASK`
- [Commit Work Events](../Commit%20Work%20Events#readme) — `PERFORM ON COMMIT`
- [Enqueue Locks](../Enqueue%20Locks#readme) — locks, allowed in `SAVE` and
  `MODIFY` but not in `READ` or `FUNCTIONAL`
- [Number Ranges](../Number%20Ranges#readme) — the canonical secondary-connection
  consumer
- [Application Log](../Application%20Log#readme) — the other one, and the
  documented alternative to corrective saves
- [Checkpoints](../Checkpoints#readme) — activating the `CC_STMT` checkpoint group
- [AUnits](../AUnits#readme) — the test-first adoption path
- [RFC Calls](../RFC%20Calls#readme) / [bgRFC](../bgRFC#readme) — the inverted pair
- [HTTP Client](../HTTP%20Client#readme) — implicit commits from a work process
  change
- [Authorization Checks](../Authorization%20Checks#readme) — the statement the
  `SAVE` contract forbids
- [Enumerated Types](../Enumerated%20Types#readme) — `if_abap_tx_read=>ty` is an
  enumerated type
- [ABAP Language Versions](../ABAP%20Language%20Versions#readme) — why the same
  code dumps in one package and logs in another
- [Function Modules](../Function%20Modules#readme) — the top include, where a
  function group's classifications live
- [Program Calls](../Program%20Calls#readme) — `SUBMIT`, banned in both phases
- [Dynamic Method Calls](../Dynamic%20Method%20Calls#readme) /
  [Runtime Type Services](../Runtime%20Type%20Services#readme) — how the demo probes
  for, and calls, a class that may not exist on your release

---

## Sources

- [CL_ABAP_TX](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPRAP_CL_ABAP_TX.html)
- [Restrictions in Transactional Phases](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINVALID_STMTS_IN_TX.html)
- [API Classifications](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPAPI_CLASSIFICATION.html)
- [Restrictions in RAP Handler and Saver Methods](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINVALID_STMTS_IN_RAP_METHODS.html)
- [CL_ABAP_TX and API Classifications (executable example)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCL_ABAP_TX_ABEXA.html)
- [transactional phase](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTR_PHASE_GLOSRY.html)
- [transactional contract](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTRANSACTIONAL_CONTRACT_GLOSRY.html)
- [classified API](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCLASSIFIED_API_GLOSRY.html)
- [transaction owner](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTRANSACTION_OWNER_GLOSRY.html)
- [ABAP contract checks](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCONTRACT_CHECKS_GLOSRY.html)

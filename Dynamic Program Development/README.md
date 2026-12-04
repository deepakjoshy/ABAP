# Dynamic Program Development — the 36 Subroutine Pools You Cannot Free, the `sy-subrc = 8` That Already Rolled Back Your LUW, and the Repository Write With No Authorization Check

ABAP can write ABAP. Four statements — `GENERATE SUBROUTINE POOL`, `READ REPORT`,
`SYNTAX-CHECK` and `INSERT REPORT` — are listed on the source-code page as being, in
SAP's own words, *"released for use in application programming"*, and the text-element
page says the same of `READ TEXTPOOL` and `INSERT TEXTPOOL`. They build a program, or a
text pool, as the rows of an internal table and hand it to the runtime.

This note is about what happens after that, because almost every surprise in this
family is a *reporting* surprise rather than a syntax one. The statements are old,
they predate exception classes, and they signal failure through `sy-subrc` and through
output parameters that are left alone on success. Three consequences, each of which
has cost somebody a day:

- a generation failure you handled politely has **already rolled back your database
  LUW** and **already written a short dump** with your program's name on it;
- the variables that tell you *what* went wrong are **not cleared when nothing goes
  wrong**, so one reused variable reports last week's error forever;
- `INSERT REPORT` returns the **same `sy-subrc`** whether it created a new program or
  silently overwrote a colleague's, and it performs **no authorization check at all**.

SAP is unusually blunt about the whole area. The guidelines page opens with
*"Program generation should only be used as a last resort for dynamic programming"*,
the security page calls generic programming *"the most unsafe of all dynamic
programming techniques"*, and the `GENERATE SUBROUTINE POOL` page itself says the
statement *"should only be used in exceptional cases in application programs"*. Read
section 14 before you reach for any of this — there is a good chance dynamic token
specification or RTTS already solves your problem.

What bites, in roughly the order it bites:

- the two kinds of generation, and the fact that only one is temporary (section 1);
- the **36-pool ceiling** per internal session, which you cannot clear by any means
  short of ending the session (section 2);
- `sy-subrc = 8`: the handled error that still rolled back and still dumped (section 3);
- the error-reporting variables that **keep their previous values on success**
  (section 4);
- the include name that starts with `%_` and the message key that will not match the
  table it came from (section 5);
- `SYNTAX-CHECK` before generation is **redundant** — and the addition called
  `WITH CURRENT SWITCHSTATES` selects the *older* switch configuration (section 6);
- `LOAD-OF-PROGRAM`: raised by `PERFORM`, not by generation, and **not raised at all**
  by the access route SAP's own guidelines recommend (section 7);
- `INSERT REPORT`: one `sy-subrc` value for *created* and *destroyed* (section 8);
- there is **no authorization check anywhere in this family** (section 9);
- `READ REPORT`: the internal table that keeps the *previous* program's source
  (section 10);
- `DELETE REPORT` is internal-use-only and does not delete the program (section 11);
- the dynpro statements are not released for application programming at all
  (section 12);
- text elements: released, already covered elsewhere in this repository, and the one
  statement here that cannot fail (section 13);
- what to do instead, from SAP's own list (section 14).

Runnable demo: [`ydj_program_generation_demo.abap`](ydj_program_generation_demo.abap)
— six probes. It generates and calls transient subroutine pools, provokes the syntax
error, the stale-variable trap and the 255-character exception, performs the `TRDIR`
pre-check that `INSERT REPORT` does not perform for you, and finally walks into the
36-pool ceiling on purpose. **It never writes to the repository**: no `INSERT REPORT`,
no `DELETE REPORT`, no `INSERT TEXTPOOL` appears anywhere in the file.

---

## 1. Two kinds of generation, and only one of them is temporary

The guidelines page draws the distinction that decides how much damage a mistake can
do:

> "Transient program generation using GENERATE SUBROUTINE POOL, where the generated
> programs only exist in the internal session of the current program."

> "Persistent program generation with INSERT REPORT. The generated programs are saved
> as repository objects."

A transient pool is a scratch program. It has an eight-character machine-assigned
name, it is invisible to everyone else, and it evaporates when the session ends.
`INSERT REPORT` creates or replaces a **real repository object** with a name you chose,
in the system you are connected to, with rows in `TRDIR` — and with all the transport,
authorization and version implications that implies.

The two are also asymmetric in a way that is easy to miss: the transient one is
resource-limited and uncleanable (section 2), the persistent one is unlimited and
destructive (section 8).

Two more entries belong to the family and are worth naming up front, because both
read "safe" and are not:

- `SYNTAX-CHECK FOR itab` — checks source in an internal table *without* generating
  anything. Its only side effects are its output parameters and, on a generation
  error, a rollback (section 3).
- `READ REPORT` — reads existing source out of the repository into an internal table.
  Read-only, but with a stale-data trap of its own (section 10).

One alternative is worth knowing before any of this, because it covers the common case
of *letting a user look at source code* without generating anything: *"To display or
edit source code in SAP GUI interactively, the class CL_GUI_SOURCEEDIT can, for example,
be used. This class calls the ABAP Editor control."*

Three further statements exist in the same area and are **not** for you:
`DELETE REPORT` (section 11), `GENERATE DYNPRO` and the rest of the dynpro statements
(section 12). The released-statements page is careful about the boundary: the released
statements are released, but *"Some additions of the released statements and certain
statements are intended for internal system use only and must not be used in
application programs."*

---

## 2. The 36-pool ceiling you cannot clear

Two sentences on the `GENERATE SUBROUTINE POOL` page, several paragraphs apart, add up
to a hard limit:

> "In an internal session, a maximum of 36 temporary subroutine pools can be created."

> "A temporary subroutine pool created for an internal session cannot be deleted
> explicitly. It remains available from the time it is created up to the point where
> the internal session is closed."

So the budget is 36 per internal session, and nothing gives any of it back. There is
no `FREE`, no counterpart statement, no handle to release. Hit the ceiling and you get
a catchable exception:

| Exception | Runtime error | Cause (SAP's wording) |
|---|---|---|
| `CX_SY_GENERATE_SUBPOOL_FULL` | `GENERATE_SUBPOOL_DIR_FULL` | "No further temporary subroutine pools can be generated." |
| `CX_SY_GEN_SOURCE_TOO_WIDE` | `GEN_SOURCE_TOO_WIDE` | "The source code is in a table consisting of strings and the table contains lines with more than 255 characters." |

The failure mode this produces in real code is specific and nasty: **generation inside
a loop**. A helper method that generates a pool, performs one subroutine and returns is
perfectly correct and perfectly fatal on its 37th call — and the first 36 calls work,
which is exactly what makes it survive a test. The fix is not error handling, it is
caching: generate once, keep the returned name, perform many times. The pool is
addressable for the rest of the session by design —

> "Subroutines defined in the source code of the subroutine pool can be called from
> all programs that are loaded in the same internal session by specifying the program
> name prog using the statement PERFORM."

Probe 6 of the demo walks into the ceiling deliberately and prints how many pools it
managed to create. Because it exhausts the session's budget, it is the **last** probe
in the program; everything else has to run first.

### The name, and the prefix you must not borrow

`prog` receives the name, and it can be an existing character-like variable or an
inline declaration — the documented wording is *"An inline declaration DATA(var) or
FINAL(var), where a variable of type PROGNAME is declared."* The name itself is
predictable in shape:

> "The eight-character internal name of a temporary subroutine pool begins with %_T.
> This prefix is reserved for temporary subroutine pools."

That reservation is enforced on the *other* statement: `INSERT REPORT` raises an
exception when *"The program name prog begins with '%_T'."* So the two statements share
one namespace rule, and only the persistent one tells you about it.

### The source table, and one addition worth having

> "For itab, only a standard table without secondary table keys is allowed. The line
> type of itab must be character-like. A line of source code in itab can have no more
> than 255 characters. For line types with a fixed length, trailing blanks are
> ignored."

Note where the 255-character exception can actually fire. With a fixed-length line
type — `c LENGTH 255` — you physically cannot exceed it. The exception is documented
for the string case: *"The source code is in a table consisting of strings and the
table contains lines with more than 255 characters."* A table of `string` is the
convenient choice and the only one that can blow up here.

The table must also hold a whole program, not a fragment:

> "The source code in the internal table itab must contain a complete ABAP program,
> including the program-initiating statement."

And one addition is pure profit, documented on the statement's own page:

> "The addition REDUCED FUNCTIONALITY of the statement that introduces the program
> PROGRAM also works in temporary subroutine pools and its use is recommended in order
> to reduce their resource consumption."

So the first generated line should usually be `PROGRAM subpool REDUCED FUNCTIONALITY.`
rather than a bare `PROGRAM`. It is not free, though, and the `PROGRAM` page is specific
about the price: *"not all components that are loaded with a regular ABAP program are
loaded. This reduces the program load and memory consumption in the session memory.
However, the full ABAP language scope is not available for this."* Concretely, the
built-in structures `syst` and `screen` are not loaded — so *"The statements LOOP AT
SCREEN and MODIFY SCREEN are therefore not possible"* — you cannot work with the dynpros
of the main program's program group, and list spooling is unavailable. It also *"produces
a syntax check warning that indicates that not all ABAP functions are available"*, so
expect the warning and do not chase it. Use it for what SAP recommends it for: *"small
subroutine pools that only contain simple help procedures"*.

One further nicety, since debugging generated code sounds hopeless and is not:
*"Temporarily created subroutine pools can be executed in the ABAP Debugger in single
steps."*

---

## 3. `sy-subrc = 8` is not an error you handled — it already rolled back your LUW

`GENERATE SUBROUTINE POOL` has three outcomes:

| `sy-subrc` | Meaning (SAP's wording) |
|---|---|
| 0 | "Generation was successful." |
| 4 | "The source code contains a syntax error." |
| 8 | "A generation error occurred. The resulting runtime error was handled internally." |

Four is ordinary: your source is wrong, nothing happened, carry on. **Eight is not
ordinary**, and the paragraph that explains it is the single most important sentence in
this note:

> "If an exception is raised when the subroutine pool is generated, the runtime error
> is handled internally so that no programs are terminated and sy-subrc is set to the
> value 8 instead. However, there is still a database rollback and the corresponding
> short dump is saved as regular."

Read that again as a sequence of events. Your program was *not* terminated — so your
code continues, sees `8`, logs something tasteful and carries on. Meanwhile:

- **every uncommitted database change in the current LUW is gone.** The page repeats
  it for emphasis: *"If a runtime error occurs during the generation process (sy-subrc
  has the value 8), a database rollback is executed as usual."*
- **a short dump was written** and is sitting in ST22 under your program's name,
  indistinguishable at a glance from a crash that never happened.

That combination defeats the usual reasoning in both directions. Handling the return
code does not protect the transaction, because the rollback happened before you were
told. And the absence of a dump is not evidence that generation succeeded, because the
dump exists for an error the program survived.

`SYNTAX-CHECK FOR itab` behaves the same way, and says so in almost the same words:

> "If a runtime error occurs during the syntax check (sy-subrc has the value 8), a
> database rollback is executed in the usual manner. As usual, the short dump of the
> runtime error can be found in the ABAP Dump Analysis."

The operational consequences:

- **Do not generate in the middle of an open LUW.** Generate first, then do the
  database work — or accept that a `sy-subrc = 8` means you must restart the unit of
  work, not log-and-continue.
- **Branch on 8 separately from 4.** They need different handling: 4 means the source
  is wrong; 8 means the transaction is void.
- **Capture the dump ID**, which is what the `SHORTDUMP-ID` addition is for: *"If the
  subroutine pool does not contain any statically known syntax errors, but an
  exception is raised during generation, the ID of the runtime error that is assigned
  to the exception is assigned to the variable sid."* Without it you have an ST22
  entry and no link from your own log to it.

---

## 4. The error variables are not cleared on success — only `prog` is

The `error_handling` additions are a block of up to seven output parameters shared by
`GENERATE SUBROUTINE POOL` and `SYNTAX-CHECK FOR itab`:

```abap
GENERATE SUBROUTINE POOL lt_src NAME DATA(lv_prog)
  MESSAGE      DATA(lv_msg)      " text of the FIRST syntax error
  INCLUDE      DATA(lv_incl)     " which program the error is in
  LINE         DATA(lv_line)     " line number WITHIN that program
  WORD         DATA(lv_word)     " the first token with an error
  OFFSET       DATA(lv_off)      " offset of that token in its line
  MESSAGE-ID   DATA(ls_msgid)    " key into TRMSG - see section 5
  SHORTDUMP-ID DATA(lv_dumpid).  " only for sy-subrc = 8
```

Every one of them carries the same caveat on the documentation page, repeated once per
addition. For `MESSAGE`:

> "If the subroutine pool can be generated, the content of mess remains unchanged."

And identically for `incl`, `lin`, `wrd`, `off`, `mid` and `sid`. **Nothing is cleared
on success.** Meanwhile `prog` is treated the opposite way:

> "If the source code in itab has a syntax error, the subroutine pool is not generated
> and prog is initialized."

So the two halves of the statement have opposite conventions. `prog` is wiped on
failure; the diagnostics are preserved on success. The practical results:

- A reusable `lv_msg` in a loop or a helper method reports the **last failure it ever
  saw**, indefinitely, including on every subsequent successful call. Code that logs
  `lv_msg` whenever it is non-initial will log a stale error forever after the first
  real one.
- `IF lv_msg IS NOT INITIAL.` is **not** a failure test. `IF sy-subrc <> 0.` is, and
  `IF lv_prog IS INITIAL.` is.
- Inline declarations (`MESSAGE DATA(lv_msg)`) side-step the whole problem, because a
  fresh variable per statement cannot be stale. This is the rare case where the inline
  form is not just shorter but *safer*.

Probe 3 of the demo shows this directly: a failing generation, then a successful one
through the same variables, then the message printed again — unchanged.

One more asymmetry worth knowing: the diagnostics describe **only the first** error.
*"the text of the error message for the first syntax error is assigned to the variable
mess"*, *"the line number of the first syntax error"*, *"the first token with an
error"*. There is no list. Fix one, regenerate, find the next.

### Generation errors fill the same fields as syntax errors

A generation error is not a syntax error:

> "Generation errors can occur, for example, if the program contains errors in
> declaration statements that are not identified in the static syntax check."

And when one happens, `mess`, `incl`, `lin`, `wrd`, `off` and `mid` are all filled too
— *"If a generation error occurs (see the addition SHORTDUMP-ID), mess is also filled
with the corresponding error message."* So the fields alone cannot tell you which kind
of failure you had. Only `sy-subrc` (4 versus 8) can, and only `sy-subrc = 8` means the
rollback in section 3 happened.

---

## 5. The include name that is not an include, and the message key that will not match

Two of the seven diagnostics behave in ways nothing in their names suggests.

**`INCLUDE` when there is no include.** The addition reports which program the first
error sits in, which matters because generated source can pull in real include
programs with the `INCLUDE` statement. When the error is in your own table rather than
an include, you still get a name:

> "If the first syntax error in the source code occurs in itab, incl is assigned the
> internal name that would have been returned if generation in prog had been
> successful. This name always begins with %_."

So a value in `incl` does not mean the error is in an include program. A `%_` prefix
means the error is in the table *you* passed; anything else is a real include name. Code
that prints `incl` as *error in include &1* is wrong about half the time.

**`MESSAGE-ID` and the key that does not fit its own table.** `mid` is a key into
`TRMSG`, the table of syntax-error message texts. The documentation states both the
table key and the required ABAP type, and they are *different*:

> "The key of the database table TRMSG consists of the components SPRAS of length 1,
> KEYWORD of length 20, and MSGNUMBER of length 4."

> "The data object mid must have the data type TRMSG_KEY from the ABAP Dictionary,
> which consists of the components SPRAS with length 1, KEYWORD with length 20, and
> MSGNUMBER with length 3."

Four on the database, three in the structure you must use. That is not a documentation
slip — the missing character is load-bearing:

> "The component MSGNUMBER is used for a three-character ID. The fourth position can
> contain a blank character or a letter. For error messages with multiple parts that
> fill more than one line in the database table TRMSG, all parts have the same
> three-character ID. The fourth character indicates the part of the message."

A long error message is stored as several rows sharing a three-character ID and
differing in a fourth character you are never given. Hence the instruction that
follows, which is the only way the read works:

> "The return value in mid only contains the three-character ID of a syntax error
> message. For example, to use SELECT to read all parts of an error message from table
> TRMSG, the key component MSGNUMBER must be specified generically in the WHERE
> condition, for example, by using LIKE and the wildcard character %."

So the obvious equality read returns nothing at all:

```abap
" WRONG - msgnumber is CHAR 4 on the database, mid gives you 3 characters
SELECT SINGLE * FROM trmsg
  WHERE spras     = @sy-langu
    AND keyword   = @ls_msgid-keyword
    AND msgnumber = @ls_msgid-msgnumber
  INTO @DATA(ls_wrong).

" RIGHT - and it is a multi-row read, because long messages are split
SELECT * FROM trmsg
  WHERE spras   = @sy-langu
    AND keyword = @ls_msgid-keyword
    AND msgnumber LIKE @lv_pattern    " lv_pattern = ls_msgid-msgnumber && '%'
  INTO TABLE @DATA(lt_parts)
  ORDER BY PRIMARY KEY.
```

For most purposes the `MESSAGE` addition already gives you the readable text and you
never need `TRMSG`. `mid` earns its place when you want the message in a *different*
language than the one the generation ran in.

---

## 6. `SYNTAX-CHECK` before generation is redundant — and it can disagree

The instinct is to check first and generate second. The documentation closes that
down:

> "It is not necessary to execute the statement SYNTAX-CHECK directly before GENERATE
> SUBROUTINE POOL or GENERATE REPORT, since the syntax check is always performed when
> these statements are executed."

Generation already checks, and already reports through the same seven additions. A
preceding `SYNTAX-CHECK` buys you nothing — and it can cost you something, because the
two statements do not necessarily check against the same system configuration.

`GENERATE SUBROUTINE POOL` is fixed:

> "For the syntax check, the switch configuration of Switch Framework is used as it was
> when the current transaction was called."

`SYNTAX-CHECK` is not, and this is where the naming turns against you:

> "This addition causes the syntax check to use the switch configuration of Switch
> Framework as it was when the current transaction was called. Without the addition,
> the switch configuration valid when the statement is executed is used."

The addition is spelled `WITH CURRENT SWITCHSTATES`, and it selects the configuration
*as it was when the transaction started* — the **older** of the two. Leaving it out
selects the configuration *now*. If you read the word "current" as "now", you have the
meaning exactly backwards, and you have also chosen the one setting that does **not**
match what `GENERATE SUBROUTINE POOL` will use a few lines later.

So: a pre-check without the addition can pass source that generation then rejects, or
reject source that generation accepts, whenever a switch changed during the
transaction. SAP explains why generation is pinned rather than live:

> "Using the switch configuration available when the transaction was called for the
> syntax check ensures that the entire transaction is executed using the same switch
> configuration (guaranteed by Switch Framework)."

If you do run a standalone `SYNTAX-CHECK` — the legitimate case is validating source
you are *about to store* rather than generate — specify `WITH CURRENT SWITCHSTATES` to
match generation behaviour, and be aware of the mandatory half of the syntax:

> "At least one of the two additions PROGRAM or DIRECTORY ENTRY must be specified. If
> both additions are specified, the program properties are determined by the structure
> dir."

Both additions exist to answer *as what kind of program should this source be checked*.
There is no default, and when both are given, `dir` silently wins over `prog`.

### The language version is inherited, not chosen

For generation there is no addition at all:

> "The syntax rules of the ABAP language version of the creating program also apply to
> the subroutine pool created."

A report running as Standard ABAP generates Standard ABAP; the same code in a cloud
project generates under the restricted scope — and `GENERATE SUBROUTINE POOL` and
`INSERT REPORT` are themselves outside that scope. For `SYNTAX-CHECK` the version comes
from the properties you supplied: *"The ABAP language version used for the syntax check
is either taken from program prog or from component UCCHECK of structure dir."* See
[ABAP Language Versions](../ABAP%20Language%20Versions#readme) for what `UCCHECK`
actually is and why an unknown value there is the most restrictive outcome rather than
the most permissive.

---

## 7. `LOAD-OF-PROGRAM` is raised by `PERFORM`, not by generation — and not at all by the route SAP recommends

A generated subroutine pool can have a program constructor, and the obvious place to
initialise its global data is there. The timing is not obvious at all.

Generation does not run it. The *call* does:

> "When a subroutine is called for the first time in the subroutine pool, this is
> loaded into the internal session, and the event LOAD-OF-PROGRAM is raised."

Once. Not again:

> "Each time a procedure of the same compilation unit is called again by a caller of
> the same internal session, the event LOAD-OF-PROGRAM is no longer raised."

So between `GENERATE SUBROUTINE POOL` and the first `PERFORM` the pool exists but has
never executed a line. Anything the constructor sets up is unavailable to code that
inspects the pool without performing anything.

**And now the trap.** SAP's own guidance for what a generated pool should contain is:

> "Since subroutines are now obsolete as a method of program modularization, a
> temporary subroutine pool created using GENERATE SUBROUTINE POOL should only contain
> a single initial subroutine that calls a method of a local class and does not contain
> any other functional code."

with the matching note that *"absolute type names can be used to access the local
classes of a generated subroutine pool"*. Take that second route — skip the entry
subroutine, address the local class directly by its absolute type name — and the
`LOAD-OF-PROGRAM` page says what happens:

> "If a program is only loaded because declarations are required of it, for example,
> when using absolute type names, the LOAD-OF-PROGRAM event is not raised. The program
> constructor is only executed if an executable unit of the program is called
> afterwards."

The program constructor **does not run**. Loading a program for its declarations is not
executing it. Two access paths to the same generated pool, one of them documented as
the modern option, and only one of them runs your initialisation. If the generated
globals matter, either keep the entry `PERFORM` or move the initialisation into the
local class's own static constructor, where it is tied to the class rather than to how
the program was loaded.

### `IF FOUND` runs the constructor even when it performs nothing

The external `PERFORM` has an addition meaning *do nothing if it is not there*, and it
is not quite as inert as it sounds:

> "With the addition IF FOUND, the statement PERFORM can trigger the execution of the
> event block LOAD-OF-PROGRAM even if no subroutine is performed."

> "If not already loaded, an existing program is loaded into the internal session
> independently from the addition IF FOUND."

So a misspelled subroutine name plus `IF FOUND` is not a no-op: the pool is loaded, the
constructor runs, its side effects happen, and your call does nothing — silently,
because that is the entire purpose of `IF FOUND`. Without the addition you would at
least have been told: *"a catchable exception of the class
CX_SY_DYN_CALL_ILLEGAL_FORM or CX_SY_PROGRAM_NOT_FOUND is raised"*.

### The constructor must finish

> "Any statements that exit the event block LOAD-OF-PROGRAM like RETURN raise the
> runtime error SYSTEM_LOAD_OF_PROGRAM_FAILED and lead to errors from the extended
> program check."

`RETURN` dumps. A message of type `E` dumps for the same reason. In generated code,
where a template may be assembled from fragments, a stray `RETURN` in the constructor
is a runtime error nothing catches — and the guidance is blunter still: *"Since the
behavior of messages depends on the context, where a program is loaded, you should not
use them at all."*

---

## 8. `INSERT REPORT`: one `sy-subrc` value for *created* and *destroyed*

The statement's first paragraph contains the whole problem:

> "This statement passes the content of itab to the ABAP program specified in prog in
> the repository as source code. If a program with the specified name already exists,
> its source code is overwritten. Otherwise a new program with the name specified in
> prog and the source code from itab is created in the repository."

There is no addition that means *only if new*. There is no existence check. And the
return code does not distinguish the two cases:

| `sy-subrc` | Meaning (SAP's wording) |
|---|---|
| 0 | "The program specified in prog was successfully created or overwritten." |
| 4 | "An error occurred when creating or overwriting the program specified in prog." |

So `sy-subrc = 0` means *either* that the program you asked for was created, *or* that
somebody else's program was replaced with yours, completely, with nobody asked. SAP's
own warning is the strongest wording in the whole family:

> "The statement INSERT REPORT must be used with extreme caution, because it can
> completely overwrite existing programs without warning. Any inadvertent overwriting
> can be prevented by checking whether the specified name already exists in the NAME
> column of the system table TRDIR."

That check is yours to write, every time, before the statement:

```abap
SELECT SINGLE name, subc, uccheck FROM trdir
  WHERE name = @lv_target
  INTO @DATA(ls_trdir).
IF sy-subrc = 0.
  " The program exists. This INSERT REPORT would replace it entirely.
  " Decide deliberately - there is no undo and no prompt.
ENDIF.
```

The name rules make accidental collisions easier than you would like:

> "prog must be a character-like flat data object, which can contain no more than 30
> characters, and whose content is not case-sensitive."

Case-insensitive, so `zmy_gen` and `ZMY_GEN` are the same program; and 30 characters,
so a generated-name scheme that appends a key can silently truncate several distinct
keys onto one name. Both failure modes end at the same place: a program overwritten
with content meant for a different one, reported as `sy-subrc = 0`.

### The properties are decided by which additions you omit

With no additions at all, creating and overwriting behave differently. On creation,
defaults are applied — including *"The original language is set to the system language
stored in the profile parameter zcsa/system_language."* On overwrite, existing
properties are kept, with the documented exception that *"The date and time of the last
change are set to the current value."*

The additions and their sharp edges:

| Addition | What it does | The edge |
|---|---|---|
| `MAXIMUM WIDTH INTO wid` | longest source line length, type `i` | purely informational |
| `KEEPING DIRECTORY ENTRY` | keep the existing properties | *"only effective when a program is overwritten"*, and it specifically also keeps the ABAP language version |
| `PROGRAM TYPE pt` | `c` length 1 program-type ID | *"case-sensitive IDs"* — `1` executable, `F` function pool, `I` include, `J` interface pool, `K` class pool, `M` module pool, `S` subroutine pool, `T` type pool |
| `FIXED-POINT ARITHMETIC fp` | `X` or blank | blank **deactivates** it — a property almost no modern program wants off |
| `VERSION vs` | ABAP language version | see below |
| `DIRECTORY ENTRY dir` | whole `TRDIR` structure | *"Invalid content produces invalid program properties."* |

`VERSION` deserves its own warning, because it writes a single character that governs
the program's entire language scope:

> "Technically, the addition supplies the column UCCHECK of database table TRDIR.
> Values other than the ones shown here should not be specified. If incorrect values
> are specified as a literal and this is known statically, a syntax error occurs.
> Unknown values, on the other hand, are always saved in the database table TRDIR.
> Values not contained in the above table act as a version that does not support
> language elements."

Three statements in a row, each narrowing the protection: a *literal* wrong value is a
syntax error; a wrong value in a *variable* is written to the database unchecked; and
the resulting program is treated as supporting **no language elements at all**. A
one-character slip in a computed version ID produces a repository object that cannot
compile, with nothing anywhere having objected. The valid IDs are `X` (Standard ABAP),
`2` (ABAP for Key Users), `3` and `4` (restricted object use, without and with dynamic
language elements), `5` (ABAP for Cloud Development) and `-` (the obsolete Non-Unicode
ABAP). There is also an obsolete `UNICODE ENABLING` addition with the same meaning,
which *"cannot be specified"* together with `VERSION`.

For `DIRECTORY ENTRY`, the documented discipline is read-then-modify, never
construct-from-scratch:

> "When using the addition DIRECTORY ENTRY, it is strongly recommended that the content
> of structure dir is set only by reading the properties of an existing program from
> database table TRDIR, and subsequently making specific changes to individual
> components."

### Two exceptions for the same mistake

The 255-character line limit applies to both generation statements, and they raise
different exceptions for it:

| Statement | Exception |
|---|---|
| `GENERATE SUBROUTINE POOL` | `CX_SY_GEN_SOURCE_TOO_WIDE` |
| `INSERT REPORT` | `CX_SY_WRITE_SRC_LINE_TOO_LONG` |
| `READ REPORT` | `CX_SY_READ_SRC_LINE_TOO_LONG` |

One mistake — a line that does not fit — and three class names to catch depending on
which direction the source was moving. A `CATCH` list assembled for one of these
statements will not cover the others.

---

## 9. There is no authorization check anywhere in this family

One sentence, on the overview page for dynamic program development:

> "The statements for dynamic program development do not perform authorization checks
> or other checks. These must be programmed separately."

Not a weak check. Not a check you can configure. None. `INSERT REPORT` will overwrite
any program in the repository for any user who can reach the line of code that calls
it, in any system, regardless of their development authorization, regardless of whether
the system is open for changes, regardless of transport locks. The authorization
concept you rely on everywhere else simply is not consulted.

That is consistent with the broader security page, which lists the statements where no
implicit check happens — `CALL TRANSACTION` without `WITH AUTHORITY-CHECK`, `SUBMIT`
for programs without authorization groups, *"SQL reads performed on database tables"* —
and concludes:

> "Any places in a program that a user can reach without sufficient authorizations and
> where no implicit authorization check takes place must be secured explicitly using
> the statement AUTHORITY-CHECK and the result of the check analyzed carefully."

For this family specifically, the documentation names the function modules that
reproduce the checks the development tools make:

> "The function module RS_ACCESS_PERMISSION performs all authorization checks that are
> also performed when the ABAP Editor is called."

> "The function module TR_SYS_PARAMS and other function modules of the function pool
> STR9 determine whether repository objects can be changed."

So a defensible `INSERT REPORT` is preceded by at least three things you wrote
yourself: an authorization check, a *may this system be changed* check, and the `TRDIR`
existence check from section 8.

### SAP's own worked example of how bad it gets

The security page ships a deliberately terrible program and describes it without
hedging:

> "The following program is a perfect example of a worst case scenario. Every user with
> authorization for this program can enter and execute source code at will. The minimum
> action that must be taken is to check the development authorization of the current
> user (see the example for authorizations). Another option is to check whether the
> system in question is a development or production system. Checking entered program
> code, on the other hand, is very difficult, particularly if the entire program is
> modifiable (as here) and not just a single line in a pattern."

The last clause is the design advice hiding in a security warning: **checking a whole
generated program is not realistically possible**, so do not build one. Build a
template that is statically checkable and substitute into holes:

> "For this reason, it is recommended that all other dynamic programming techniques are
> tried before resorting to program generation. If it is absolutely necessary to use
> program generation, the dynamic parts of programs should be kept as few as possible.
> Persistently saved forms are useful here, in which only placeholders are replaced by
> dynamic parts and which can otherwise be checked statically. If the content for the
> placeholders of the forms originate outside the program, they must be checked in
> accordance with how they are used in the form."

The hazard has a name — an ABAP command injection, *"Injection of malicious ABAP
statements by an attacker"* — and it subsumes every other injection class, because code
you generate can contain anything, including SQL:

> "Generic programming is the most unsafe of all dynamic programming techniques. In
> principle, the ABAP statement injections cover all individual security risks that can
> occur in dynamic programming, and most significantly SQL injections."

Where a placeholder must be filled from outside, the escaping is the same toolkit used
elsewhere in this repository — `CL_ABAP_DYN_PRG` and the built-in `escape` function —
and for the specific case of Native SQL inside generated code, *"the input key must be
escaped using the method ESCAPE_QUOTES of the class CL_ABAP_DYN_PRG to prevent SQL
injections"*. See [Dynamic SQL](../Dynamic%20SQL#readme) and
[Native SQL & ADBC](../Native%20SQL#readme) for the same class in its other roles.

### There is a log, and it is off, and it is useless where you develop

> "The profile parameter abap/dyn_abap_log can be used to activate logging of all
> dynamic source code changes using GENERATE SUBROUTINE POOL INSERT REPORT, and DELETE
> REPORT. The database table DYNABAPHDR then contains the associated events, which can
> be evaluated using the program RDYNABAP_SHOW. The generic programming statements are
> also used by the development tools, which means logging of this kind is useful only
> in non-development systems."

Worth knowing on two counts. It is the only forensic trail for *who generated what*,
and it is a profile parameter, so it is a Basis request rather than a code change. The
closing caveat is the honest part: in a development system the ABAP Editor itself uses
these statements constantly, so the log drowns. On a production system, where nothing
should be generating ABAP, every entry is interesting.

---

## 10. `READ REPORT`: the internal table that keeps the previous program's source

`READ REPORT` is the read-only member of the family and the foundation of the template
pattern SAP recommends. Its trap is the familiar one in this note — the failure path
leaves your variables alone:

> "This statement reads the source code of the program specified in prog from the
> repository and copies its lines into the internal table itab. The previous content of
> itab is deleted. If the program cannot be loaded, the content of itab remains
> unchanged."

Success clears and refills the table. Failure leaves it exactly as it was. Loop over a
list of program names into one reused table without checking `sy-subrc`, and a name
that cannot be read does not give you an empty table — it gives you the **previous
program's source**, which you then happily modify and generate.

| `sy-subrc` | Meaning (SAP's wording) |
|---|---|
| 0 | "The program was imported." |
| 4 | "The specified program was not found in the repository." |
| 8 | "The specified program is a system program protected against reads." |

The `8` is worth noticing: some programs cannot be read at all, and the code for that
is not the code for *not found*. A utility that treats anything non-zero as *missing*
will report SAP system programs as nonexistent.

The line type decides whether a long line is a problem:

> "When the line length of the internal table is fixed, it must be long enough for the
> longest program line. Program lines that are too long raise a catchable exception. In
> the case of the line type string, the length of each line depends on the length of
> the imported program line. An empty program line produces an empty string."

So a table of `string` cannot overflow on the way *in* (only on the way back out
through generation, section 2), and it is the right default here. The exception for the
fixed-length case is `CX_SY_READ_SRC_LINE_TOO_LONG`. `MAXIMUM WIDTH INTO wid` tells you
the longest line that was read, which is how you would size a fixed table if you
insisted on one.

One structural caveat applies to anything built on top of this:

> "A precise working knowledge of the programs' structures and names is vital if the
> statement READ REPORT is used for programs organized in a master program and with
> include programs when they were created in the ABAP Workbench."

`READ REPORT` reads **one** source unit, not a program plus its includes. For a global
class or a function group, the name you must pass is the generated master program's,
not the one you see in ADT — the same problem [Text Elements](../Text%20Elements#readme)
documents for `READ TEXTPOOL`.

### The pattern this statement exists for

> "To minimize the risks involved, it can be useful to save templates with correct
> syntax that adhere to the guidelines in the repository. READ REPORT can then be used
> to load the templates as templates for dynamically generated programs, in which only
> small parts are changed or added at runtime."

That is the shape to copy: a real, transportable, statically checked, syntax-correct
program containing placeholder tokens; `READ REPORT` to load it; a string replacement
for each placeholder, each validated for what it will become; `GENERATE SUBROUTINE
POOL` to run it. Nothing about the program's structure comes from outside — only the
contents of the holes.

---

## 11. `DELETE REPORT` is internal-use-only, and it does not delete the program

The page opens with the two-line banner that appears on exactly the statements you must
not touch:

> "This statement is for internal use only."
> "It must not be used in application programs."

It is documented here only because it is the statement people reach for after
`INSERT REPORT`, and because its behaviour is surprising even for the system code that
is allowed to use it:

> "Deletes the source code, properties, text elements, and generated form of the
> program, whose name is contained in the data object prog. An entry for prog in the
> database table TADIR remains unchanged."

> "This statement does not delete the package assignment, the documentation, or the
> variants of the program in prog on the database. For this reason, the function module
> RS_DELETE_PROGRAM should be used to delete a program completely."

So the statement removes the program's body and leaves its registration — a `TADIR`
entry, a package assignment, documentation and variants for an object with no source.
The documented route for removing a program is **`RS_DELETE_PROGRAM`**, not this
statement, and that is true even inside the system code that may legally call it.

It also carries a `STATE` addition for choosing between the active and inactive
versions (`A` or `I`, *"which is checked statically if specified as a literal"*) — the
only member of the family that distinguishes them, while `READ REPORT` simply states
that *"By default, the source code of the active version of the program is read."*

---

## 12. The dynpro statements are not released at all

For completeness, because the family is sometimes described as *generating programs and
screens*. The screens half is off limits:

> "The statements for creating and editing dynpros are not released for application
> programming and cannot be used in application programs."

`GENERATE DYNPRO` carries the internal-use banner, takes its input as four separate
structures and tables matching DDIC structures `D020S` (header), `D021S` (field list),
`D022S` (flow logic) and `D023S` (matchcode information), and has one detail worth
borrowing as general knowledge about this family's return codes: it uses `sy-subrc` to
say **where** the error is, not how bad it is.

| `sy-subrc` | Meaning (SAP's wording) |
|---|---|
| 0 | "The dynpro was generated." |
| 4 | "The dynpro could not be generated. The specified error position is in the flow logic." |
| 8 | "The dynpro could not be generated. The specified error position is in the field list." |

Note that `8` here is *not* the rollback-and-dump case from section 3. Across this
family a return code of 8 means different things on different statements, which is a
good reason to look it up rather than assume.

---

## 13. Text elements: released, and the one statement here that cannot fail

`READ TEXTPOOL` and `INSERT TEXTPOOL` belong to the same released set and are already
covered in depth in [Text Elements](../Text%20Elements#readme) — the whole-pool
overwrite, the empty table that deletes every text element, the eight leading blanks
for selection texts, the `D` that pulls a Dictionary text. Only one thing is worth
restating here, because it is the family's reporting problem in its purest form:

> "The statement INSERT TEXTPOOL always sets sy-subrc to the value 0."

And two of its no-op conditions:

> "If an invalid language is specified in lang, no text pool is created or overwritten."

> "If a nonexistent program is specified in prog, no text pool is created or
> overwritten."

Put together: pass a bad language key or a program name that does not exist, and
nothing happens and the return code says success. There is no signal of any kind. The
only verification available is to `READ TEXTPOOL` it back. The language operand has one
more hole worth knowing — *"If lang contains a space, the behavior is undefined"* —
which is what you get from an unfilled variable.

---

## 14. What to do instead, from SAP's own list

The guidelines page is the part of this documentation most worth reading before writing
any of the code above, because its entire argument is "do not":

> "Program generation has a lot of conceptual problems such as checking, testing, and
> editing the new programs. In addition, programs generated hastily can be a security
> risk because they cannot be statically checked. Creating programs is usually very
> intensive in terms of runtime and resources."

The recommended alternatives, in the order the page gives them:

- **Dynamic token specification** — operands or whole clauses supplied as character-like
  data objects in parentheses: dynamic attribute access, dynamic method calls, dynamic
  type specification when creating anonymous data objects, dynamic clauses in internal
  table access and in ABAP SQL. The decisive advantage is stated plainly: *"The dynamic
  token specification has the advantage that only parts of the statements are dynamic.
  The rest can be checked statically."*
- **Runtime Type Services** — RTTI to interrogate types (*"The capabilities of RTTI
  extend far beyond the statement DESCRIBE FIELD"*) and RTTC to build them, *"if the
  CREATE DATA statement does not offer sufficient options for the planned
  implementation (for example, building new structures)"*.
- **Field symbols and data references** on top of either.

And the verdict:

> "These methods, combined with field symbols and data references, are now usually
> sufficient for most tasks that could only be solved using program generation in older
> releases."

The documentation then does something unusual and useful: it shows the same task twice.
A generated program whose *"only reason for generating the program are dynamic reads on
a database table"*, and the replacement — an anonymous data object plus a dynamically
specified token — about which it says the second version *"is performed much more
efficiently"*. If your generation exists because a table name or a row type is dynamic,
it is the example you are in.

### The one real argument for generation

It is not expressiveness, it is amortisation:

> "Another reason is the processing speed. When program generation is used, the costs
> incurred due to checking and generation occur less frequently than with the other
> dynamic methods. However, program generation usually has worse system performance
> than dynamic token specification."

Two claims that sound contradictory and are not. Generating once and performing a
million times pays the parse cost once, where a dynamic token is re-resolved on every
execution. But the generated code itself runs *slower* than the equivalent statement
with a dynamic token. So generation wins only in the narrow case of very many
executions of the same generated shape within one session — and loses on everything
else, including the ability to be checked.

It is also normal and expected inside the system itself:

> "Unlike application programs, system programs usually frequently rely on program
> generation and the associated language constructs. Examples include the generation of
> proxy classes for Web Dynpro or Web Services. ABAP Editor itself also uses statements
> such as READ REPORT and INSERT REPORT."

### If you do generate: the documented shape

> "Even generated programs should always adhere to the predefined guidelines. For
> example, in a generated subroutine pool the program logic should be
> implemented/generated in the form of local classes. The generated functions are
> usually called by means of a single subroutine that is used as an entry point into the
> generated local classes (see the following example)."

Which produces the one place in modern ABAP where writing a subroutine is correct:

> "Subroutines in generated subroutine pools are an exception to the rule, which states
> that subroutines should no longer be created, and an exception to the rule, which
> states that subroutines should no longer be called."

Two rules suspended for one construct. The entry `FORM` exists purely because `PERFORM`
is the only way into a generated pool that does not require an absolute type name — and,
per section 7, the only way that runs `LOAD-OF-PROGRAM`. Accessing the local classes by
absolute type name *"violates the rule Only call suitable procedures externally"*, which
SAP notes without forbidding.

---

## Quick reference

| Thing | Value |
|---|---|
| Temporary pools per internal session | 36, and *"cannot be deleted explicitly"* |
| Temporary pool name | 8 characters, prefix `%_T`, type `PROGNAME` |
| Source line limit | 255 characters, all statements |
| `prog` for `INSERT REPORT` | max 30 characters, **not** case-sensitive |
| `itab` requirement | standard table, no secondary keys, character-like line type |
| `GENERATE SUBROUTINE POOL` `sy-subrc` | 0 ok, 4 syntax error, **8 generation error + rollback + dump** |
| `INSERT REPORT` `sy-subrc` | 0 created **or overwritten**, 4 error |
| `READ REPORT` `sy-subrc` | 0 ok, 4 not found, 8 read-protected system program |
| `INSERT TEXTPOOL` `sy-subrc` | always 0 |
| On generation failure | `prog` is initialized |
| On generation success | `mess`/`incl`/`lin`/`wrd`/`off`/`mid`/`sid` are **unchanged** |
| `incl` starting with `%_` | the error is in your table, not in an include |
| `mid-msgnumber` | 3 characters; the `TRMSG` key column is 4 — read with `LIKE` |
| Switch config for `GENERATE` | always as at transaction call |
| Switch config for `SYNTAX-CHECK` | as at statement execution, unless `WITH CURRENT SWITCHSTATES` |
| `LOAD-OF-PROGRAM` of a generated pool | first `PERFORM` only; **never** via absolute type name |
| Authorization check | none, on any statement in this family |
| Logging | `abap/dyn_abap_log` -> `DYNABAPHDR`, report `RDYNABAP_SHOW` |
| Line-too-long exceptions | `CX_SY_GEN_SOURCE_TOO_WIDE` / `CX_SY_WRITE_SRC_LINE_TOO_LONG` / `CX_SY_READ_SRC_LINE_TOO_LONG` |
| Pool-directory-full exception | `CX_SY_GENERATE_SUBPOOL_FULL` (`GENERATE_SUBPOOL_DIR_FULL`) |
| Internal use only | `DELETE REPORT`, `GENERATE DYNPRO`, all dynpro statements |

## Rules of thumb

- **Try not to be here.** Dynamic token specification plus RTTS covers almost every
  case that needed generation in older releases. Generation costs you the syntax check,
  the extended program check, ATC, where-used and testability in one move.
- **Generate once, perform many times.** 36 is the entire session budget and nothing
  returns it. A pool generated per call, per row or per loop iteration is a defect with
  a delayed fuse.
- **Treat `sy-subrc = 8` as a lost transaction, not a handled error.** The rollback and
  the short dump already happened. Do not generate inside an open LUW.
- **Use inline declarations for every `error_handling` addition.** They cannot go
  stale, and a reused `MESSAGE` variable reports the previous failure forever.
- **Test success with `sy-subrc`, never with the message variable.**
- **Never `INSERT REPORT` without first reading `TRDIR`,** checking authorization with
  `RS_ACCESS_PERMISSION`, and confirming the system may be changed with the `STR9`
  function modules. The statement itself checks nothing.
- **Generate from a stored template, not from string concatenation.** A real repository
  program with placeholder tokens is statically checkable; an assembled program is not,
  and SAP says checking one is *"very difficult"*.
- **Keep one entry `FORM` that calls a local class method** — it is the documented
  shape, and it is the only access route that runs `LOAD-OF-PROGRAM`.
- **Add `REDUCED FUNCTIONALITY` to the generated `PROGRAM` statement** for small helper
  pools, and expect its syntax check warning. It costs you `syst`, `screen`, `LOOP AT
  SCREEN`, the main program's dynpros and list spooling — none of which a generated
  helper should be touching anyway.
- **Use a `string` line type for the source table.** It cannot overflow on `READ
  REPORT`, and it is the only line type where the 255-character rule can actually raise
  — which is better than a fixed type silently truncating your intent at 72 characters.
- **Switch on `abap/dyn_abap_log` in production systems.** Nothing there should be
  generating ABAP, so every entry is worth reading.

## Documentation-state notes

- The `PERFORM` page's exception paragraph reads *"If the statically or dynamically
  specified subroutine or program does not exist at runtime and the addition IS FOUND
  is not specified"*. The addition is `IF FOUND`; `IS FOUND` does not exist. Quoted
  verbatim above with the typo intact, because the sentence is otherwise the only
  statement of which exceptions the missing-subroutine case raises.
- The `MESSAGE-ID` addition documents the `TRMSG` key as four characters and the
  mandatory `TRMSG_KEY` structure as three. Both are stated on the same page, and
  section 5 above takes them as deliberate rather than as an error, because the
  following paragraph explains the fourth character's purpose and tells you to read
  with `LIKE`.
- `GENERATE REPORT` still has a documentation page and is the older sibling of
  `GENERATE SUBROUTINE POOL`. It is not covered here; the `SYNTAX-CHECK` page names
  both in the same sentence, so the redundancy point in section 6 applies to it too.

## Sources

All ABAP keyword documentation, release 8.16, base
`https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/`:

- [`ABAP for Dynamic Program Development`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_LANGUAGE_DYNAMIC.html) — the *no authorization checks* sentence and the alternatives list
- [`ABAP Source Code - Dynamic Creation and Editing`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_GENERIC_PROGRAM.html)
- [`GENERATE SUBROUTINE POOL`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPGENERATE_SUBROUTINE_POOL.html) — the 36-pool limit, the cannot-be-deleted rule, the `sy-subrc = 8` rollback, `%_T`, `REDUCED FUNCTIONALITY`
- [`GENERATE, error_handling`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPGENERATE_SUBR_ERROR_HANDLING.html) — all seven additions, the unchanged-on-success rule, `TRMSG`
- [`INSERT REPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINSERT_REPORT.html) — the overwrite warning, the `TRDIR` pre-check, the property tables, `VERSION`
- [`INSERT REPORT, UNICODE ENABLING` (obsolete)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINSERT_REPORT_OBSOLETE.html)
- [`READ REPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPREAD_REPORT.html) — the unchanged-on-failure rule and the three return codes
- [`SYNTAX-CHECK FOR itab`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPSYNTAX-CHECK_FOR_ITAB.html) — the redundancy statement and `WITH CURRENT SWITCHSTATES`
- [`DELETE REPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPDELETE_REPORT.html) — internal use only, and `RS_DELETE_PROGRAM`
- [`INSERT TEXTPOOL`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINSERT_TEXTPOOL.html) and [`Text Elements - Dynamic Creation and Editing`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENTEXTPOOL.html)
- [`Dynpros - Dynamic Creation and Editing`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_GENERIC_DYNPRO.html) and [`GENERATE DYNPRO`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPGENERATE_DYNPRO.html)
- [`LOAD-OF-PROGRAM`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPLOAD-OF-PROGRAM.html) — the absolute-type-name rule and `SYSTEM_LOAD_OF_PROGRAM_FAILED`
- [`PERFORM, subr_identifier`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPPERFORM_FORM.html) — the external dynamic call and what `IF FOUND` still does
- [`Dynamic Programming - Guidelines`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENGENERIC_PROGR_GUIDL.html) — transient vs persistent, "last resort", the two-versions-of-one-task example
- [`ABAP Command Injections`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENGENERIC_PROG_SCRTY.html) — the worst-case example, the template advice, `abap/dyn_abap_log`
- [`SQL Injections Using Generic Programming`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSQL_INJ_GEN_PROG_SCRTY.html) and [`ABAP command injection` (glossary)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_COMM_INJECTION_GLOSRY.html)
- [`Authorization Checks`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENAUTHORITY_SCRTY.html) — the statements with no implicit check
- [`PROGRAM`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPPROGRAM.html) — `REDUCED FUNCTIONALITY` and what it costs
- [`Overview of ABAP Program Types`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENPROGRAM_TYPE_OVIEW.html) and [`subroutine pool` (glossary)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSUBROUTINE_POOL_GLOSRY.html)

## Related notes in this repository

- [Dynamic Method Calls](../Dynamic%20Method%20Calls#readme) — the other half of dynamic invocation: calling code that already exists, and the include-list rule for names from outside
- [Runtime Type Services](../Runtime%20Type%20Services#readme) — RTTI and RTTC, the first alternative SAP names in section 14
- [Dynamic SQL](../Dynamic%20SQL#readme) — dynamic token specification where it is most common, and `CL_ABAP_DYN_PRG` in its usual role
- [Native SQL & ADBC](../Native%20SQL#readme) — why generated Native SQL needed `ESCAPE_QUOTES` before ADBC existed
- [ABAP Language Versions](../ABAP%20Language%20Versions#readme) — what `TRDIR-UCCHECK` is, and why an unknown version ID is the most restrictive outcome
- [Text Elements](../Text%20Elements#readme) — `READ TEXTPOOL` / `INSERT TEXTPOOL` in full, including the master-program name problem
- [Program Calls & ABAP Memory](../Program%20Calls#readme) — `SUBMIT` and `CALL TRANSACTION`, the other statements that take a program name from a variable
- [Exception Flow](../Exception%20Flow#readme) — why a statement that sets `sy-subrc` instead of raising needs a different discipline
- [Checkpoints](../Checkpoints#readme) — the short-dump machinery that section 3's "saved as regular" refers to

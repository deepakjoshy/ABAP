# Logical Databases (LDB) — the `GET` That Reads Nodes You Never Declared, the Hidden Selection Field `LDB_PROCESS` Can Still Fill, and the Work Area Reset to Hexadecimal Zero

A **logical database** is a reusable read service: a tree of DDIC tables, one
selection screen, one database program full of `SELECT` loops, and a set of
events your report hooks into with `GET`. You never write the `SELECT`. You
declare which nodes you want with `NODES`, you write `GET node.` blocks, and the
runtime drives your report from the outside.

The documentation is unambiguous about their status:

> "Logical databases should no longer be used because they are based on cross-program usage of global data, implicit subroutine calls and reporting event control, and therefore do not comply with modern concepts. No new logical databases should be created."

So why write this up? Because the same overview page carries the second half of
that advice — the half that keeps the topic alive:

> "The function module `LDB_PROCESS` can be used to access existing logical databases. This function module can be also called from a method."

Existing logical databases are not going away: they ship with the standard
system and sit underneath classic reports that are still in daily use. The
documentation's own worked example is vendor master data with its company-code
and FI-document subtrees (`LFA1` / `LFB1` / `LFC1` / `BKPF`), which is exactly
the kind of hierarchy a new service class would otherwise have to re-derive by
hand. Reaching for the existing logical database through `LDB_PROCESS` is the
documented alternative — and that call behaves *differently* from the classic
linkage in ways that are documented but easy to miss.

Three of those differences will cost you real time:

- a `GET` on a deep node makes the logical database read **every node above it**,
  whether or not you declared a work area for it and whether or not you wrote an
  event block — you control read **depth**, never read **breadth**;
- a selection field hidden by a selection screen version is hidden **only on the
  screen**: "the associated selections still exist and can be processed
  internally in the program or filled when called using the function module
  `LDB_PROCESS`";
- the interface work area is reset to **hexadecimal zero**, not to its initial
  value, both at the end of a hierarchy level and for every field you left out
  of a `GET ... FIELDS` list.

And the one that matters most for a modern caller: calling an existing logical
database through `LDB_PROCESS` **skips the `pai` subroutine**, which is exactly
where the documentation says selection checks — including authorization checks —
are normally programmed.

The sections below are in roughly the order the surprises arrive:

- the four moving parts, the node types, and the two hard limits (section 1);
- read depth vs read breadth (section 2);
- `NODES` is also a selection screen statement (section 3);
- the work area is shared global data, not a parameter (section 4);
- hexadecimal zero, in two separate places (section 5);
- `GET ... FIELDS` and what field selection actually reads (section 6);
- `GET` blocks are procedures, so `DATA` in them is local (section 7);
- `CHECK SELECT-OPTIONS` and its four restrictions (section 8);
- `REJECT`, plus a documentation defect worth recognising (section 9);
- `END-OF-SELECTION` outside a logical database (section 10);
- `LDB_PROCESS`: what is skipped, what still runs (section 11);
- the callback contract and the `check` parameter (section 12);
- reentrancy and the three named exceptions (section 13);
- rules of thumb (section 14).

The runnable companion is
[`ydj_ldb_process_demo.abap`](./ydj_ldb_process_demo.abap), which calls the
SAP-delivered demo logical database `F1S` through `LDB_PROCESS`. It needs **no
program attribute and no Logical Database Builder object**, which is itself the
point of section 11.

---

## 1. The four moving parts, the node types, and the two limits

A logical database `ldb` consists of:

| Part | Name | Maintained in |
|---|---|---|
| Structure | the node tree | transaction SE36 |
| Selection include | `DBldbSEL` | SE36 |
| Database program | `SAPDBldb` | SE36 |
| Your report | `NODES` + `GET` blocks | SE38 / ADT |

The structure is a strict tree: "There is exactly one node at the highest level
(the root)", "Each node can have one or more branches", "Each node can follow
exactly one other node".

**Limit 1 — the tree is capped:**

> "For technical reasons, there is an upper limit of 300 nodes in the structure of a logical database."

**Limit 2 — the selection include is not yours to include:**

> "This include program must not be included explicitly in the database program using an `INCLUDE` statement. It is included in the database program and linked programs automatically when it is generated."

Nor is the generated skeleton yours to rename:

> "The predefined `NODES` or `TABLES` statements and the predefined names of the automatically created include programs and subroutines must not be modified."

> "User-defined include programs must follow the naming convention `DBldbFnnn`, otherwise they cannot be transported by the logical database."

That last sentence is the one that bites during a transport: an include added
with a tidy custom name works perfectly in development and simply is not in the
transport request.

### Node types

| Type | Data type comes from | Node name | `TYPE` on `NODES` |
|---|---|---|---|
| `T` | DDIC flat structure or database table or view | **must** equal the structure name | not allowed |
| `S` | any DDIC data type | may differ from the type name | not allowed |
| `C` | a type pool type | may differ | not allowed |
| `A` | a **list** of DDIC types; the report picks one | may differ | **mandatory** |

For type `T` only, "the statements `NODES` and `TABLES` have the same meaning" —
which is why so much old code declares logical-database nodes with `TABLES` and
looks like it is doing something else entirely. The documentation states the
preference plainly:

> "`NODES` and not `TABLES` should always be used for interface work areas for logical databases to make clear that they are nodes of logical databases."

Type `A` is the odd one: the report chooses the type with `NODES node TYPE t`,
the database program receives that choice in a generated internal table
`dyn_node_types`, and `PUT` is issued against a **field symbol** `<node>`
instead of the node name. Type `A` also has a different lifetime, see section 4.

---

## 2. You control read depth. You do not control read breadth.

This is the most expensive misunderstanding about logical databases, and the two
halves of it are documented on two different pages.

Your `GET` statements decide how **deep** the tree is walked:

> "If a program does not contain a `GET` statement for every node in a logical database, all nodes that are located in the path from the root to the nodes named by `GET` statements are processed."

So a report that only writes `GET lfb1.` still causes `LFA1` to be read. That
part surprises nobody for long. The second sentence is the expensive one:

> "The logical database reads all data from all nodes that are not defined for field selection using `SELECTION-SCREEN FIELD SELECTION` in the logical database and are located on the access path of the logical database superior to `node`. This is independent of whether `GET` event blocks have been defined for these nodes or not."

Every node on the path from the root to your node is read, and unless the
logical database defines field selection for that node, it is read **in full** —
all columns — regardless of whether you wrote an event block for it. Deleting a
`GET` event block does not make the read cheaper. The only documented lever that
reduces what is read for an intermediate node is field selection, and only for
nodes the logical database was *built* for it (section 6).

The flip side limits what you can see:

> "However, only the data of those nodes can be accessed for which a work area was declared using the `NODES` (or `TABLES`) statement."

So there are three distinct states a node can be in, and they are easy to
confuse:

| Node is on the access path, with | `NODES` | `GET` block | Read from the database | Visible in your program |
|---|---|---|---|---|
| both | yes | yes | yes | yes |
| a work area only | yes | no | yes | yes, as a global work area |
| neither, field selection defined | no | no | key fields only | no |
| neither, no field selection | no | no | yes, in full | no |

The last two rows are the ones worth remembering: a node you never mentioned is
still read. With field selection defined for it, the documentation narrows that
read to the keys:

> "For nodes without a `NODES` (or `TABLES`) statement, only the key fields are read, since the logical database needs the key fields to build the access path."

The database program itself can see which of these states each node is in. A
generated internal table is available inside `SAPDBldb`:

```abap
DATA: BEGIN OF get_events OCCURS 10,
        node(10),
        kind,
      END OF get_events.
```

with `kind` carrying `X` (both `GET` and `GET LATE`), `G`, `L`, blank, or the
interesting one:

> "`W`: Node is not addressed using `GET` or `GET LATE`. A subordinate node, however, is addressed using `GET` or `GET LATE`."

`W` is precisely the pass-through node of the last two table rows — requested by
nobody, read anyway. A database program *can* read `get_events` and do less work
for `W` nodes; whether a given one does is a property of that database program,
and worth checking in `SAPDBldb` before concluding that a slow report is the
report's fault.

---

## 3. `NODES` is also a selection screen statement

`NODES` looks like a declaration. It is also, silently, a screen definition:

> "The statement `NODES` (or `TABLES`) of the executable program controls the structure of the standard selection screen of the logical database. Only those input fields are displayed for whose nodes or a node lying directly below in the hierarchy a corresponding `NODES` (or `TABLES`) statement appears in the executable program."

Said the other way round, from the selections page:

> "When the selection screen of an executable program is created, only those database-specific selection criteria and parameters are displayed for whose associated tables interface work areas are also declared using `NODES` or `TABLES` in the program."

**Consequence:** removing a now-unused `NODES` statement during a cleanup
removes input fields from a selection screen that users, variants and batch jobs
depend on. The change looks like dead-code removal in the diff. It is a UI
change, and a variant that filled the removed field will no longer behave the
same way.

Parameters in the selection include are bound to a node explicitly:

```abap
SELECT-OPTIONS slifnr FOR lfa1-lifnr.
PARAMETERS     pbukrs LIKE lfb1-bukrs FOR TABLE lfb1.
```

> "If only `lfa1` but not `lfb1` is declared as an interface work area in an executable program, `slifnr` appears on the selection screen, but not `pbukrs`."

### Hiding a field does not remove the selection

Selection screen versions (`SELECTION-SCREEN BEGIN OF VERSION` with
`SELECTION-SCREEN EXCLUDE`) suppress individual input fields. They suppress the
*display* only:

> "The excluded input fields are not displayed, but the associated selections still exist and can be processed internally in the program or filled when called using the function module LDB_PROCESS."

A selection screen version is a usability device, never an access control. The
underlying selection criterion is still there, still passed to the database
program, and `LDB_PROCESS` can fill it from code without ever rendering a
screen. If a field must not be usable, the restriction belongs in
`authority_check_node` or in the `SELECT`, not in a screen version.

---

## 4. The interface work area is shared global data, not a parameter

Nothing is passed to a `GET` block. The node work area is a global data object
that the database program writes and your report reads, and the documentation is
explicit about which old mechanism it behaves like:

> "Table areas declared with `NODES` behave like common data declared with the addition `COMMON PART`. They are shared by the programs of a program group."

Two consequences follow directly.

**Your report can write to it.** An assignment to a node work area inside a
`GET` block changes the same data object the database program is using. Nothing
stops it and nothing warns about it. In SAP's own example, `put_lfb1` selects
with `WHERE lifnr = lfa1-lifnr` — reading a work area that the report's
`GET lfa1` block had full write access to a moment earlier. Whether a particular
database program reads a particular component after your event block is a
property of `SAPDBldb`, which is the point: it is not knowable from your side.

**The data outlives the event block.** For types `T`, `S` and `C`:

> "For nodes of type A, the data is available only within the event blocks. For all other types, the data is available in the entire executable program."

So after the last `GET sflight`, the variable `sflight` is still readable in
`END-OF-SELECTION`. That is genuinely useful, and it is also why reading a node
work area outside its own event block is unsafe: what it contains then is either
a row from an earlier iteration or hexadecimal zeros, depending on whether a
hierarchy level ended in between (section 5). The documentation pins the
level-end case only, so neither reading is something to rely on. Type `A` is the
exception to the whole paragraph — outside its event block the data is not
available at all.

---

## 5. Hexadecimal zero, in two separate places

The work area is **not** cleared to its initial value. It is overwritten with
hexadecimal zeros, which for a character-like field is not a blank and for a
packed field is not a valid number.

Place one, at every level change:

> "At the end of a hierarchy level of the logical database, all fields of the work area `node` are set to hexadecimal zero."

Place two, for every column you did not ask for in a field-selection `GET`:

> "The content of the remaining fields of the work area is set to hexadecimal zero."

Why this matters more than it sounds: hexadecimal zero is not the initial value
of a character-like, numeric or date field, so the usual emptiness tests do not
recognise it. `IF sflight-planetype IS INITIAL.` is **not** a reliable test for
the statement *this column was not read*, and neither is a comparison against a
blank or a zero literal. The documentation gives no exception class and no
`sy-subrc` for either case — the work area simply contains a value you did not
write and did not read from the database.

The same hexadecimal-zero convention appears in the extract dataset family —
see [Extract Datasets](../Extract%20Datasets#readme), section 7 — which is the
other classic feature built on the same reporting runtime. Treat it as a
property of that generation of statements rather than a one-off.

---

## 6. `GET ... FIELDS` reads less, but never less than the key

Field selection is the one documented way to make a logical database read fewer
columns. It must be prepared on the logical database side with
`SELECTION-SCREEN FIELD SELECTION FOR NODE|TABLE node`, and then requested on
the consumer side:

```abap
NODES spfli.
...
GET spfli FIELDS cityfrom cityto.
```

> "The `FIELDS` addition of the statement `GET` defines which fields of the database table, except the primary key, are to be read by the logical database."

The primary key is always read — the logical database needs it to build the
access path — so a field list is a reduction of the non-key columns only.

Mechanically, the request arrives in the database program as a generated deep
internal table `select_fields` of type `rsfs_fields` (type pool `RSFS`), with
components `tablename` and `fields`, and `fields` is shaped so that it can be
dropped straight into a dynamic `SELECT` list. SAP's own `put_spfli` reads it
once per run with `STATICS` and then selects dynamically.

Two things to carry away:

1. **Field selection only works if the database program implements it.** The
   `GET ... FIELDS` addition is a *request*: the runtime fills `select_fields`,
   and it is `put_node` that has to build its `SELECT` list from it. A database
   program that ignores `select_fields` and keeps `SELECT *` still costs a full
   read. The documentation describes the hexadecimal-zero blanking of the
   remaining fields as an effect of the `FIELDS` addition, but does not say
   which side performs it, so what a report sees in that mismatched case is not
   resolved by the documentation — read `put_node` before trusting either
   outcome.
2. The same list is passed through `LDB_PROCESS` in the `FIELD_SELECTION`
   parameter, typed `rsfs_fields` as well.

For the whole-node equivalent on the selection side — user-chosen criteria for
arbitrary components — see dynamic selections (`SELECTION-SCREEN DYNAMIC
SELECTIONS`), passed through `LDB_PROCESS` in `EXPRESSIONS` as `rsds_texpr`
from type pool `RSDS`, and from a caller as `SUBMIT ... WITH FREE SELECTIONS`.

---

## 7. `GET` blocks are procedures, so `DATA` inside them is local

An event block looks like a label followed by statements, which makes it look
like the declarations inside it belong to the program. They do not:

> "The event blocks after `GET` are implemented internally as procedures. Declarative statements in `GET` event blocks create local data."

So a counter declared with `DATA` *inside* a `GET` block is local data in a
procedure that runs once per row, which — by the ordinary rule for local data in
a procedure — starts from its initial value again on every call. Accumulating
into it does not work. The two fixes are to declare the counter in the global
declaration part, or to use `STATICS`, the device SAP's own `put_spfli` example
uses in the database program to keep its one-time read of `select_fields`.

This also explains a detail that confuses people reading old reports: identical
`DATA` statements in two different `GET` blocks are two different variables, and
neither is visible to the other.

---

## 8. `CHECK SELECT-OPTIONS` has four restrictions and all four are quiet

`CHECK SELECT-OPTIONS` tests the current node's work area against **all**
selection tables linked with that node. It exists because the logical database's
own selection may be coarser than the report needs. Each of its four documented
restrictions fails silently rather than loudly.

**1. The node is resolved statically, from the source text:**

> "The name of the node is taken statically from the next highest `GET` statement in the program."

Not from where execution came from — from the nearest preceding `GET` statement
*in the program source*. Moving the statement during a refactor changes which
node it checks, with no syntax error.

**2. It does nothing for most node types:**

> "The statement `CHECK SELECT-OPTIONS` is only effective when the type of the current node of the logical database is a DDIC database table."

That is node type `T` only. On a type `S` or `C` node the statement compiles,
runs, and filters nothing.

**3. Inside a loop it is a different statement:**

> "If the statement is listed within a loop, then only the current loop pass is exited."

followed by the documentation's own advice:

> "The statement `CHECK SELECT-OPTIONS` should not be used within a loop, since it otherwise only exits the current loop pass."

**4. With dynamic selections it only sees part of the criteria:**

> "If the node is intended for dynamic selections, the statement evaluates only those selection criteria that were declared using the `NO DATABASE SELECTION` addition of the `SELECT-OPTIONS` statement."

`NO DATABASE SELECTION` is the addition that keeps a selection table *out* of
the logical database:

> "If this addition is specified, the selection table is not passed to the logical database as a dynamic selection after selection screen processing."

So the two additions are two halves of one decision: filter in the database
program, or filter in the report with `CHECK SELECT-OPTIONS`. Declaring neither,
on a dynamic-selection node, means the criterion is applied by the logical
database and the `CHECK` ignores it.

Finally, the performance note, which reads as a warning rather than a
recommendation:

> "For performance reasons, the `CHECK` statement should only be used to check data selections during `GET` events if the selections provided by the logical database are not sufficient."

Rows filtered by `CHECK SELECT-OPTIONS` have already been read from the
database. The filter is free of network cost only in the sense that the cost was
already paid.

Uncatchable failures on this statement: `CHECK_SELOPT_ILLEGAL_OPTION`,
`CHECK_SELOPT_ILLEGAL_SIGN`, `CHECK_ADDR_NOT_ALLOC` — the first two are how a
hand-filled `RANGES` table with a bad `SIGN`/`OPTION` shows up, which is a
general selection-table hazard rather than a logical-database one. See
[Selection Tables](../Selection%20Tables#readme).

---

## 9. `REJECT`, and a documentation defect worth recognising

`REJECT` abandons the current `GET` event and skips the subtree below it;
`REJECT node` resumes at a **named higher** node. Its two surprising properties
are already covered in
[Program Flow Control](../Program%20Flow%20Control#readme), Trap 10 — it acts
on the current `GET` event rather than on the place it is written, and it is
forbidden in methods — so they are not repeated here.

Two additions specific to this note.

**The target node must be above the current one, and getting that wrong is
uncatchable:**

> "node can be a flat character-like data object that, when the statement is executed, must contain the name of a node that lies above the current node in the logical database hierarchy."

with the failure being a short dump, not an exception:

> "Cause: The table whose name is in the field dbtab is not active, that is, the table is not above the current table in the database hierarchy. Therefore, the processing cannot continue with the next data record of this table."
>
> Runtime error: `REJECT_TABLE_NOT_FOUND`

The operand is a *character-like data object*, so the node name is typically a
literal or a variable and is **not** checked at compile time. `REJECT 'SFLIGHT'`
in a program whose current node is `SFLIGHT` itself, or a mistyped name, is a
runtime dump in a production report.

**The documentation defect.** On release 7.58 the `REJECT` page opens with:

> "The statement END-OF-SELECTION is only intended for use in executable programs that are linked with a logical database."

That sentence belongs to the `END-OF-SELECTION` page and has been pasted onto
`REJECT`. The sentences after it describe `REJECT` correctly. Worth recognising
for a practical reason: when a page for an obsolete feature contradicts itself,
the surrounding prose is the reliable part and the opening summary is not. It is
also a reminder that these pages are no longer actively curated.

---

## 10. `END-OF-SELECTION` in a program *without* a logical database

Useful far outside logical databases, because almost every report that uses
`END-OF-SELECTION` today has no logical database at all.

> "If the executable program is linked with a logical database, END-OF-SELECTION is raised if the logical database has completed its work."
>
> "In an executable program without a logical database, END-OF-SELECTION is raised directly after START-OF-SELECTION (or START-OF-EDITING)."

So in a normal report, `END-OF-SELECTION` is not a phase — it is the block that
runs right after `START-OF-SELECTION` finishes. It buys nothing except an extra
event block, and the documentation says so:

> "In an executable program without a logical database, there is no need to implement the event block END-OF-SELECTION."

The habit of parking the ALV display in `END-OF-SELECTION` is harmless, but it
does not give the code a *later* execution point than the end of
`START-OF-SELECTION`. For which exits reach it and which skip it, see
[Program Flow Control](../Program%20Flow%20Control#readme), Trap 5 —
`STOP` raises it, `RETURN` and `EXIT` skip it.

---

## 11. `LDB_PROCESS`: what is skipped, and what still runs

`LDB_PROCESS` is the supported way to use an existing logical database from
modern code. It is also the only way to use one more than once:

> "Multiple logical databases can be called at the same time and a single logical database can be called more than once in the same executable program."

No screen is involved and no event is raised:

> "When a logical database is called using the function module LDB_PROCESS, the selection screen of the logical database is not displayed and is filled using interface parameters of the function module instead. The logical database does not raise any GET events and passes the read data to callback routines during the call instead."

> "the statement PUT does not raise an event and ensures that the corresponding callback routine is called in the calling program instead."

### The call sequence, and the two routines that are gone

| Linked executable program | `LDB_PROCESS` |
|---|---|
| — | `ldb_process_init` |
| `init` | `init` |
| `pbo`, before each screen display | **not called** |
| `pai`, on each user action | **not called** |
| — | `ldb_process_check_selections` |
| `put_node` | `put_node` |
| `authority_check_node`, from `PUT` | `authority_check_node`, from `PUT` |

> "None of the subroutines used for selection screen processing when linked with executable programs are called and the runtime framework does not trigger any reporting events in the calling program."

### The headline: `pai` is where the checks live

The restriction is stated flatly on the `LDB_PROCESS` page:

> "The subroutine pai is not called, which means that checks on selection criteria and parameters programmed in the routine are not executed."

And on the example page, describing what `pai` is *for*:

> "The user input on the selection screen can be, for example, checked for authorizations in the subroutine pai. Other checks, such as plausibility or value range checks, are also possible here."

Put the two sentences side by side: the routine the documentation nominates as
the place for authorization and plausibility checks is the routine
`LDB_PROCESS` does not call. A report rewritten as a class calling
`LDB_PROCESS` can therefore read data the same user could not have read through
the original report — not because anyone removed a check, but because the check
lived in a screen event that no longer happens.

This is a documented behaviour with a documented fix:

> "These restrictions can be bypassed by inserting the subroutines ldb_process_init and ldb_process_check_selections in the database program."

`ldb_process_check_selections` is called in `pai`'s place, reports failure
through its `subrc` parameter, and can return a message:

> "Is called instead of the subroutine pai if the logical database is called without selection screen processing by the function module LDB_PROCESS."

> "If its input/output parameter subrc is not set to zero, the function module LDB_PROCESS raises the exception LDB_SELECTIONS_NOT_ACCEPTED."

> "A message in SYMSG format can be assigned to the structured input/output parameter msg. This message is then available to the caller of the function module in the system fields sy-msg...."

**In practice.** Before moving a classic report onto `LDB_PROCESS`, read `pai`
in `SAPDBldb` for that logical database. Anything it checks is now the caller's
responsibility. If the logical database is a custom one, add
`ldb_process_check_selections` to the database program so both doors enforce the
same rules.

### What still runs: node authorization checks

`authority_check_node` is reached from `PUT`, not from the screen processor, so
it survives:

> "If the subroutine authority_check_node exists in the database program, the statement PUT branches to this subroutine first."

> "Called automatically by the statement PUT node. An authorization check for the affected node node from the structure of the logical database can be incorporated into this subroutine."

So a logical database that places its `AUTHORITY-CHECK` per node is unaffected
by `LDB_PROCESS`; one that places it in `pai` is not. That distinction is worth
establishing before trusting either. See
[Authorization Checks](../Authorization%20Checks#readme) for the statement
itself.

### Parameters, and the precedence rule

| Parameter | Kind | Type | Purpose |
|---|---|---|---|
| `LDBNAME` | import | — | name of the logical database |
| `VARIANT` | import | — | a selection screen variant of `SAPDBldb` |
| `EXPRESSIONS` | import | `rsds_texpr`, type pool `RSDS` | dynamic selections |
| `FIELD_SELECTION` | import | `rsfs_fields`, type pool `RSFS` | field lists per node |
| `CALLBACK` | table | `LDBCB` | nodes, events, callback routines |
| `SELECTIONS` | table | `RSPARAMS` | values for criteria and parameters |

> "If multiple selections are passed at the same time using multiple parameters, values passed in SELECTIONS and EXPRESSIONS overwrite the values in VARIANT."

A variant is therefore a set of defaults, not a floor. One row in `SELECTIONS`
silently replaces what the variant said for that criterion — intended
behaviour, and an easy way to widen a selection that was deliberately narrowed
in the variant.

The documentation anchors the semantics to statements that are already familiar:

> "The data is passed in the same way as when using the addition WITH SELECTION-TABLE in a program call using SUBMIT."

> "The data is passed in the same way as when using the addition WITH FREE SELECTIONS in a program call using SUBMIT."

See [Program Calls](../Program%20Calls#readme) for the `SUBMIT` side of that.

---

## 12. The callback contract, and the `check` parameter

Under `LDB_PROCESS`, read depth moves from your `GET` statements into the
`CALLBACK` table:

> "If the function module LDB_PROCESS is used for calls, the read depth is determined by the node name passed to the parameter CALLBACK."

Line type `LDBCB`: `LDBNODE`, `GET`, `GET_LATE`, `CB_PROG`, `CB_FORM`.

> "When an internal table is passed to the parameter CALLBACK, at least one of the columns GET or GET_LATE must be filled with X for each node."

A callback routine is a **subroutine**, not a method, with a fixed interface:

```abap
FORM subr USING node TYPE ldbcb-ldbnode
                wa   [TYPE t]
                evt
                check.
```

SAP's own runnable example types the first parameter `TYPE ldbn-ldbnode` rather
than `TYPE ldbcb-ldbnode`. Both appear in the documentation; the demo in this
folder follows the runnable example.

Four properties of that interface are worth knowing before writing one.

**1. No `NODES` statement is needed anywhere:**

> "The program that calls the function module LDB_PROCESS and the program that contains the callback routine do not need to declare any interface work areas using NODES or TABLES."

This is what makes `LDB_PROCESS` usable from a class: the work area arrives as a
parameter instead of as shared global data.

**2. One routine per node, or no typing at all:**

> "If the callback routine is used for one node only, the TYPE can be used to reference the data type of the node in the ABAP Dictionary. Only then can the individual components of structured nodes be addressed directly in the subroutine. If the callback routine is used for multiple nodes, the TYPE addition cannot be used."

A single shared callback for several nodes means an untyped `wa` and
component-by-component access through field symbols. One routine per node is
almost always the better trade — see
[Field Symbols](../Field%20Symbols#readme) if the shared variant is unavoidable.

**3. `evt` distinguishes the two moments:**

> "evt contains G or L, depending on whether it refers to the event GET or GET LATE."

> "For the event GET, the callback routine is called directly after the data of the node is read and before the processing of the subordinate subtree. For the event GET LATE, the callback routine is called after the subordinate subtree is processed."

**4. `check` is an output, and it is pre-filled with `X`:**

> "check enables the callback routine to modify the further processing of the program (but only if evt contains G). When the subroutine is called, the parameter is given the value X. If the parameter is initial when the subroutine is exited, this indicates that the entire lower subtree should not be processed using LDB_PROCESS. This is the same behavior as when a GET event block is exited using CHECK in executable programs."

Two practical notes. First, the default is *continue* — the parameter arrives as
`X`, so forgetting it changes nothing, and `CLEAR check.` is an explicit prune.
Second, `check` is a `USING` parameter in the interface above, so it is passed
by reference and the assignment is visible to the function module; this is the
one place in the contract where a callback writes rather than reads. The
documented payoff:

> "This option improves performance if it is able to prevent unnecessary data from being read."

Pruning in the `G` callback of a parent is the `LDB_PROCESS` equivalent of
`REJECT`, and unlike `REJECT` it is a plain assignment with no program-flow
magic.

---

## 13. Reentrancy, and the three named exceptions

| Exception | Documented cause |
|---|---|
| `LDB_ALREADY_RUNNING` | "A logical database cannot be called again if the current call has not yet ended." |
| `LDB_NOT_REENTRANT` | "A logical database can be called more than once in a row only if its database program contains the subroutine ldb_process_init." |
| `LDB_SELECTIONS_NOT_ACCEPTED` | raised from `ldb_process_check_selections`; details in `sy-msg...` |

> "The remaining exceptions are described in the documentation of the function module."

`LDB_ALREADY_RUNNING` is the recursion guard: calling `LDB_PROCESS` for the same
logical database *from inside one of its own callback routines* is not possible.
`LDB_NOT_REENTRANT` is the sequential one:

> "For non-adjusted logical databases, the function module does not allow the same logical database to be called more than once in a row."

and the condition for it to be allowed is strict — the routine must exist **and**
report success:

> "If a logical database is to be called more than once consecutively, the subroutine must exist and its input/output parameter subrc must be set to zero. If the parameter subrc is not set to zero, the function module LDB_PROCESS raises the non-class-based exception LDB_NOT_REENTRANT."

This is the trap that only appears in production: a service class that reads a
logical database once per sales order works perfectly in a unit test with one
order and raises `LDB_NOT_REENTRANT` on the second row of a real run — against
an SAP-delivered logical database whose database program is not yours to
change. There is no exception class
here — these are non-class-based exceptions, so they are handled through the
`EXCEPTIONS` block of `CALL FUNCTION` and `sy-subrc`, never with `TRY`. See
[Function Modules](../Function%20Modules#readme) and
[Exception Flow](../Exception%20Flow#readme).

The companion demo calls `F1S` twice in a row deliberately and reports which
outcome occurred rather than predicting it.

---

## 14. Rules of thumb

**Maintaining a linked report:**

- Count the `NODES` statements before deleting one. It is a screen change.
- Assume every node from the root to the deepest `GET` is read in full. If the
  report is slow, the fix is usually a narrower logical database or no logical
  database, not a leaner event block.
- Treat work areas as shared mutable globals. Do not write to them.
- Do not test a work area field with `IS INITIAL` to decide whether it was
  read — it is hexadecimal zero, not initial.
- Declare counters and buffers globally or with `STATICS`, never with `DATA`
  inside a `GET` block.

**Calling one from modern code:**

- Read `pai` in `SAPDBldb` first and re-implement what it checks, or add
  `ldb_process_check_selections` to the database program if it is yours.
- One callback routine per node, fully typed.
- `CLEAR check.` as early as the data allows; it is the only pruning lever.
- Handle `LDB_NOT_REENTRANT` explicitly if the call can happen twice in one
  session, and check whether the logical database has `ldb_process_init`.
- Do not rely on a selection screen version to keep a field out of reach.

**Writing something new:** do not create a logical database. The
documentation's replacement is a global class, and the modern equivalents of
what logical databases provided — a reusable read service with a stable
hierarchy, central authorization and declarative selection — are CDS view
entities with associations and access control. See
[CDS Associations](../CDS%20Associations#readme) and
[CDS Access Control](../CDS%20Access%20Control#readme).

---

## Running the demo

[`ydj_ldb_process_demo.abap`](./ydj_ldb_process_demo.abap) is a plain executable
program. It needs **no logical database attribute** in the program properties,
because it reaches the SAP-delivered demo logical database `F1S` through
`LDB_PROCESS`. It makes no database writes, sets no locks, issues no
`COMMIT WORK` and displays no screen of its own beyond the standard selection
screen.

What it observes, in order:

1. a shallow call with a callback for the root node only, showing that read
   depth comes from `CALLBACK`;
2. a deeper call adding the next node, with `CLEAR check.` pruning the subtree
   after a fixed number of rows;
3. the second consecutive call itself, which either succeeds or raises
   `LDB_NOT_REENTRANT` — both are documented outcomes, and the program reports
   which one happened instead of asserting one.

The `F1S` hierarchy used is `SPFLI` as root with `SFLIGHT` below it, as in SAP's
own `DEMO_LOGICAL_DATABASE` example.

---

## Sources

All links are pinned to AS ABAP release 7.58 on the versioned documentation
host. The `latest` host currently serves an application shell without page
content, so a pinned release is the only reliable reference for this family.

- [Logical Databases (LDB, Obsolete)](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb.htm)
- [LDB - Structure](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_structure.htm)
- [LDB - Database Program](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_program.htm)
- [LDB - Selections](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_selections.htm)
- [LDB - Field Selections](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_field_selections.htm)
- [LDB - Free Selections](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_free_selections.htm)
- [LDB - Linkage with Executable Programs](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_usage_executable.htm)
- [LDB - Calls Using a Function Module](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_usage_function.htm)
- [`NODES`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapnodes.htm)
- [`PUT`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapput.htm)
- [`GET node`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapget-.htm)
- [`CHECK SELECT-OPTIONS`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapcheck_select-options.htm)
- [`REJECT`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapreject.htm)
- [`END-OF-SELECTION`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapend-of-selection.htm)
- [`SELECT-OPTIONS, NO DATABASE SELECTION`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapselect-options_no_db_sel.htm)
- Examples: [Logical Database](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_example.htm) | [Database Program](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenldb_program_example.htm) | [Call by Function Module](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenlogical_database_abexa.htm)

## Related notes in this repository

- [Program Flow Control](../Program%20Flow%20Control#readme) — `REJECT`, `STOP`, and which exits reach `END-OF-SELECTION`; read its Trap 10 before section 9 here
- [Selection Tables](../Selection%20Tables#readme) — `SELECT-OPTIONS`, `RANGES`, `SIGN`/`OPTION`, the tables `CHECK SELECT-OPTIONS` evaluates
- [Program Calls](../Program%20Calls#readme) — `SUBMIT ... WITH SELECTION-TABLE` / `WITH FREE SELECTIONS`, the semantics `LDB_PROCESS` borrows
- [Authorization Checks](../Authorization%20Checks#readme) — `AUTHORITY-CHECK` itself, for `authority_check_node` and for what has to be re-added after section 11
- [Function Modules](../Function%20Modules#readme) — non-class-based exceptions and the `EXCEPTIONS` block, which is how section 13 is handled
- [Exception Flow](../Exception%20Flow#readme) — why none of the `LDB_PROCESS` failures can be caught with `TRY`
- [Field Symbols](../Field%20Symbols#readme) — untyped callback work areas and type `A` nodes
- [Extract Datasets](../Extract%20Datasets#readme) — the other classic reporting feature, and the same hexadecimal-zero convention
- [Dynamic SQL](../Dynamic%20SQL#readme) — the dynamic `SELECT` list that field selection feeds
- [CDS Associations](../CDS%20Associations#readme) — the modern way to publish a hierarchy of related entities
- [CDS Access Control](../CDS%20Access%20Control#readme) — the modern way to put the authorization check next to the data instead of in a screen event

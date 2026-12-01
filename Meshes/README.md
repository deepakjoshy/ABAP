# Meshes & Mesh Paths — the to-many association that reads as one row, the `*` that returns less than `+`, and the one missing word that turns a single-row delete into a bulk delete

A **mesh** is an internal-table construct from 7.40 that almost nobody uses and that
solves a problem every ABAP program has. You have a header table and an item table.
The relationship between them — `items-parent_key = header-key` — is not written down
anywhere. It is re-typed, by hand, in every `LOOP AT lt_items WHERE ...`, every
`READ TABLE lt_header WITH KEY ...`, every `FOR ... IN ... WHERE ...` in the program.
Change the model and you go looking for all of them.

A mesh moves that relationship into the **type**:

```abap
TYPES BEGIN OF MESH ty_mesh,
        headers TYPE tt_header
                  ASSOCIATION _items TO items
                    ON parent_key = key,
        items   TYPE tt_item,
      END OF MESH ty_mesh.
```

and then every access names the relationship instead of restating it:

```abap
LOOP AT mesh-headers\_items[ mesh-headers[ key = 'X' ] ] INTO DATA(ls_item).
```

That is the whole pitch, and it is a good one. What follows is the part the pitch
leaves out — because a mesh path looks like a join, reads like a join, and is not
one. It is a sequence of internal-table key reads with a result set that
*deduplicates*, a table-expression form that silently returns *one* row out of many,
and a pair of statements where the difference between *change this row* and
*change all of them* is the word `TABLE`.

What bites, in roughly the order it bites:

- the `ON` condition is written **target-on-the-left, start-on-the-right**, so
  `ON carrid = carrid` is not a tautology and getting it backwards is not a syntax
  error (section 2);
- SAP documents the **naming convention two different ways** on two pages of the same
  release (section 3);
- mesh compatibility depends on the **associations**, not just the structure, so
  adding one association breaks every assignment and every method call that passes
  the mesh (section 4);
- a mesh path used as a **table expression** returns *one* line even when the
  association is to-many — "the first line found" — with nothing in the syntax
  marking it (section 6);
- the `source` of an initial association **does not have to exist** in the root node
  (section 7);
- a **path extension deduplicates** its result, so a two-hop path can return fewer
  rows than the hop count suggests and there is no `DISTINCT` in your source text
  (section 8);
- `*` and `+` on a transitive association are **not** *with and without self*:
  `*` *requires* the source row to exist and returns the **empty set** if it does not,
  while `+` does not care (section 9);
- `USING KEY` is the difference between an indexed read and a scan, and **its absence
  is silent** (section 10);
- adding **one path extension** to a working `LOOP AT mesh_path` imposes three new
  restrictions on what the loop body may do (section 11);
- `INSERT` through a path extension inserts **one row per row the path described**,
  not one row (section 12);
- `MODIFY mesh_path FROM wa` **does not transport** the association columns, and
  adding `TRANSPORTING` makes it *more* permissive, not less (section 13);
- `DELETE TABLE mesh_path` deletes one row, `DELETE mesh_path` deletes all of them,
  and the doc's only warning is that the word is "highly significant" (section 14);
- `SET ASSOCIATION` is the one statement that operates on the **second-last** node,
  and its `= wa` and `LIKE wa` additions want work areas of **different line types**
  (section 15).

Runnable demo: [`ydj_mesh_demo.abap`](ydj_mesh_demo.abap) — six probes, no database
access, no locks, no `COMMIT WORK`. The mesh is built from literals and rebuilt
before every probe that changes it, so each number it prints is reproducible and
cannot be explained by a previous probe.

---

## 1. What a mesh actually is

> "Meshes are instances of mesh types" ... "These are special structures whose
> components, which are referred to as nodes, are either structured internal tables
> or reference variables that refer to such internal tables."

A mesh type is "a special structure type". Everything that is true of a structure is
still true: you address a node with `-`, and

> "If no path is specified, a mesh node is handled in the same way as a regular
> structure component."

So a mesh is **additive**. Turning three existing internal tables into a mesh does
not change how existing code reads them; it adds a second way to read them. The doc
even names the migration case for the reference-typed form:

> "Reference types as components can be particularly useful when meshes are injected
> into existing programs in which suitable internal tables already exist."

Two hard limits on the node type, both worth knowing before you design around meshes:

> "The type of a mesh node must be a non-generic table type or a reference type with
> the static type of a non-generic internal table."

> "The line type of a mesh node must be structured and cannot contain internal tables
> or reference variables as components."

Substructures are fine — "Elementary data types and substructures are allowed as
components. Substructures must meet the same prerequisite." — so the limit is not
depth, it is that **no internal table and no reference variable may appear anywhere
inside a node's line type**. That rules out the deep BAPI-style structures which are
often the very reason a program has a header table and an item table. And "A mesh
type is always fully defined. Generic mesh types are not possible", so there is no
such thing as a mesh type with an open node list.

The mental model the doc offers is the DDIC one:

> "In the simplest case, the relationships implemented between mesh nodes using mesh
> associations can be compared to foreign key dependencies. Here, the start node of a
> mesh association is the check table and the target node is the foreign key table."

Note which way round that is: the **start** node is the *one* side and the **target**
node is the *many* side. That is the orientation section 2 is about.

## 2. The `ON` condition is written backwards from how you say it out loud

```abap
scarr TYPE t_scarr ASSOCIATION _spfli TO spfli ON carrid = carrid,
```

That is from SAP's own example, and it is not a tautology:

> "The left operand `tcomp` of each comparison must be a directly specified column of
> the target node and the right operand `scomp` must be a directly specified column
> of the start node that must be compatible with the column of the target node."

Target left, start right. The doc explains the choice, and the explanation is
genuinely useful:

> "In the `ON` condition, the target node components are on the left and the start
> node components are on the right, like in other statements and expressions for
> internal tables, where the columns of the table to be searched are always listed on
> the left."

The trap is that in the common case — the key column has the same name in both nodes
— **the two orders are textually identical**, so the convention costs nothing and
teaches nothing. Then you hit a model where the names differ (`ON parent_id = id`)
and a 50/50 guess is waiting. Writing it the wrong way round is not a syntax error
when both columns exist in both nodes; it is an association that resolves to the
wrong rows.

The columns must also be *directly specified* — no expressions, no `AND`-ed
inequality, no `OR`. The only shape available is one or more equality comparisons
joined with `AND`:

> "For each mesh association, a condition must be specified after `ON` that consists
> of at least one comparison for equality. Further comparisons for equality can be
> added using `AND`."

Anything else goes in the `WHERE` of the path, not in the type (section 10).

## 3. The naming convention, documented two ways in the same release

The `TYPES, association` page says:

> "The prefix `_` is recommended as the naming convention for mesh associations. The
> name that follows this prefix should contain the target node name in non-reflexive
> mesh associations."

The page describing how you *use* an association says, two clicks away in the same
8.16 tree:

> "If the recommended naming convention with the prefix `to_` in front of the name of
> the target node is used for mesh associations, however, it is redundant."

`_items` or `to_items` — SAP's own documentation recommends both, on two pages, in
the same release. The 7.40 edition of the definition page is where `to_` came from,
and it is still online:

> "The prefix to\_ is recommended as the naming convention for associations."
> — same page, release 7.40

The convention was changed to `_` at some point after 7.40 and the consumer-side page
still carries the old advice. This matters for exactly one reason: in the mesh path, `\_items~items`
is *redundant* under one convention and *informative* under the other, and the doc's
justification for omitting the node name assumes the old one. Pick one and be
consistent inside a package; `_` matches current SAP code and the CDS association
convention.

## 4. Compatibility is defined by the associations, not just by the structure

This is the quiet one, and it is the reason meshes are harder to retrofit than they
look:

> "Meshes must be fully compatible for assignments, comparisons, and parameter
> passing. Meshes are compatible if their structures are compatible, the node names
> match, and the mesh associations match in names, `ON` conditions, and the table key
> used."

Read that as a change-impact rule. Everything in the list is part of the type
identity:

| You change | Structure still compatible? | Mesh still compatible? |
|---|---|---|
| add a column to a node's line type | no | no |
| rename a node | no | no |
| **add an association** | yes | **no** |
| **rename an association** | yes | **no** |
| **add a column to an `ON` condition** | yes | **no** |
| **add or change `USING KEY`** | yes | **no** |

The bottom four rows are the problem. They are all changes that add *no data* and *no
columns* — purely declarative additions, the kind that feel free. Every one of them
makes the type incompatible with the old one. That is harmless while every reference
points at the same `TYPES` declaration, and it bites the moment there are **two**
declarations of *the same* mesh — a local copy of a type, an interface that redeclares
it, a second package that was not regenerated — because assignment, comparison and
parameter passing between them all stop compiling. The associations are "type-only
properties and also affect the compatibility of mesh types".

The escape hatch is the structure-level one, and the doc points at it:

> "In particular, the statement `MOVE-CORRESPONDING` can also be used between
> incompatible meshes and between meshes and structures."

`MOVE-CORRESPONDING` "also handles a mesh like a regular structure" — it ignores the
associations entirely and moves the nodes by name. That is the tool for crossing a
mesh-type boundary; see [CORRESPONDING Operator](../Corresponding%20Operator#readme)
for what the component matching does and does not do.

## 5. A mesh path, in its three pieces

> "A mesh path is always constructed as follows:" a root node, "An initial mesh
> association `\_associ` specification between a root node and a follow-on node", and
> optional further associations.

```
mesh-rnode \_assoc1[ source [cond] ] \_assoc2[ [cond] ] \_assoc3[ [cond] ] ...
             ^ initial, source MANDATORY   ^ extensions, brackets may be empty
```

Three details that bite later:

- The root node is restricted: "`rnode` is a node of a mesh type that must be the
  start node or target node of a mesh association of the mesh type." A node nobody
  associated with cannot start a path.
- The vocabulary changes between declaration and use, and the doc is explicit about
  it: in the definition the nodes are start/target; "In evaluations of mesh
  associations, however, they are known as entry nodes and follow-on nodes." Error
  messages and documentation use both sets.
- **A path cannot leave the mesh.** "A mesh path cannot exit a mesh. Each follow-on
  node is part of the same mesh as the root node." The documented workaround is to
  nest: "Meshes can, however, be nested by specified a mesh path expression as the
  source of the initial mesh association" — i.e. one mesh's path expression becomes
  another mesh's starting structure. (The typo is SAP's.)

References inside a mesh need no special handling: "When a mesh path is evaluated,
references to internal tables are dereferenced automatically", and the root node of a
referenced mesh is reached with `->` instead of `-`.

**Inverse associations.** An association declared one way can be walked the other way
with `\^_assoc~node`:

> "In an inverse mesh association, the entry node is a target node and the follow-on
> node is a start node of an association `_assoc` of the mesh."

For a forward association the follow-on node name is optional — "Both variants have
the same semantics" — but for an inverse one it is mandatory, and the reason is a
nice piece of language design:

> "The follow-on node `node` must be specified since the entry node can be the target
> node of different mesh associations of an identically named mesh type."

Walking backwards can be ambiguous, so the syntax makes you name the destination.
The payoff is worth stating plainly: **you never need to declare an association in
both directions.** One declaration is walkable either way, which is one fewer thing
to keep in step when the model changes.

## 6. The to-many association that reads as a single row

Used at an operand position, a mesh path is a **table expression**, and this is the
sentence to internalise:

> "The result of a mesh path expression is a line from the last path node of the mesh
> path described by the result of the mesh path and has the corresponding line type."

> "If a path node contains multiple lines that fit the description, the first line
> found is read."

One line. Always one line. There is no cardinality in a mesh association declaration
— nothing like CDS's `association of one to many` (see
[CDS Associations](../CDS%20Associations#readme), where the cardinality you declare
and the cardinality you *use* are separate problems) — so nothing distinguishes
`mesh-headers\_items[ h ]` over a to-one relationship from the same expression over a
to-many one. In probe 1 the carrier has three flights and the expression returns one,
with no exception, no `sy-subrc`, and no warning.

*First line found* also means **order-dependent**, and the order is not insertion
order: the evaluation runs "in accordance with the table key used" (quoted in full in
section 8). So the row you get can change when somebody adds a `USING KEY` or a
secondary key, with no change at the call site.

When nothing matches, the behaviour is the ordinary table-expression behaviour:

> "the exception `CX_SY_ITAB_LINE_NOT_FOUND` is raised, except when used in the
> statement `ASSIGN`, in the predicate function `line_exists`, or in the table
> function `line_index`."

So `line_exists( mesh-headers\_items[ h ] )` is a safe emptiness test and probe 1
runs both forms side by side. One more restriction follows from the flat line type of
section 1:

> "Since the lines of a mesh node cannot have tabular components, a mesh path
> expression cannot have any chainings to other table expressions."

In a write position there is a further rule: "In a write position, key fields of
primary or secondary table keys of the last path node must not be overwritten."

If you want *all* the rows, you need `LOOP AT mesh_path` or `FOR ... IN mesh_path`,
which is what the doc tells you: "Loops implemented with `LOOP AT` or `FOR` are
suitable for performing reads on all the lines described by the mesh path result."

## 7. The `source` is not looked up

The initial association needs a starting structure, and the natural thing to write is
a table expression that reads a row of the root node. You do not have to:

> "A structure specified as `source` does not need to occur as a line in the root
> node. It is a good idea to use a table expression that read a line from the root
> node."

The `source` is only ever a structure "of the line type of the root node", and its
`scomp` columns feed the `ON` condition. Probe 1 proves it with a `ty_carrier` that
has a `carrid` and nothing else, resolving the flights of a carrier that was never
looked up.

This is useful — it is how you drive a path from a key you received as a parameter
without a pointless read — and it is also the reason a mesh path can return rows for
a parent that does not exist. The one place the rule is reversed is the transitive
`*` variant in the next section but one, which is exactly why that case surprises
people.

## 8. Path extensions deduplicate

> "In the set of lines described by a path extension, each line occurs only once, even
> if it was found more than once in the evaluation of the mesh path."

The same rule applies to transitive associations: "Each line of the follow-on node
occurs only once in the result set, even if it was found more than once when the mesh
path was evaluated."

This is the single biggest semantic difference between a mesh path and the SQL join
it resembles. Probe 2 walks
`carriers\_flights[ aa ]\_bookings[ ]\_agency[ ]` over four bookings that reference
two agencies — three of them the same one — and prints both the booking count and the
agency count, so you can see the gap on your own system. A join would give four rows.
There is no `DISTINCT` anywhere in the source text to explain the difference.

Which behaviour you want depends entirely on what you are counting, and the failure
is directional: a path extension used to *aggregate* (sum the bookings per agency,
count visits) silently under-counts, while a path extension used to *collect*
(which agencies are involved?) is exactly right. The fix for the first case is to
loop the last-but-one node and read one hop at a time, not to extend the path.

A `LOOP AT mesh_path` with only an initial association does **not** deduplicate —
there is nothing to deduplicate, as the result is one set of rows in one node. The
deduplication arrives with the first `\_assoc2[ ]`, which makes it a behaviour change
caused by appending to a line, the same shape of trap as the `UNION`/`DISTINCT`
interaction in [Set Operators](../Set%20Operators#readme).

Ordering, for completeness:

> "The order in which the lines of the last path node are read depends on the order in
> which the lines were found when the mesh path was evaluated. Here, an iteration is
> performed across every follow-on node in the mesh path, in accordance with the
> table key used."

Which is to say: do not rely on it. `sy-tabix` in a mesh loop "depends on the table
key used", as in any secondary-key loop ([Internal Table
Keys](../Internal%20Table%20Keys#readme)).

## 9. `+` and `*`: the include-self variant that can return nothing

A **reflexive** (self-)association — same start and target node — can be made
transitive with `+` or `*`:

> "If an mesh association is used transitively, it is evaluated more than once when
> the mesh path is used. First, the regular result of the mesh association is
> determined. Starting with this result, the mesh association is evaluated recursively
> until no new lines are found in the follow-on node."

That is a free recursive hierarchy walk over an internal table, which is a genuinely
valuable thing to have and is the best reason in this note to use meshes at all
(compare [SQL Hierarchies](../SQL%20Hierarchies#readme), which needs HANA and a
`HIERARCHY` definition to do the same job on the database).

The difference between the two variants is where it goes wrong. The intuitive reading
is *`+` = descendants, `*` = descendants plus me*. The actual rule:

> "If `+` is specified, the result set is only determined by the results of the mesh
> associations."

> "If `*` is specified, the source of the mesh association is included in the result
> set. If the association is the initial mesh association, the line is determined from
> the specified source `source` using the primary table key and it cannot be empty.
> If no line is found, the result set is empty."

So `*` performs a lookup that `+` does not, **against the primary table key**, and
if that lookup fails the *whole result is empty* — not *the subtree without the
root*, but nothing at all. The doc states the asymmetry plainly:

> "For a result set created with `+`, a line of an initial mesh association described
> using `source` does not need to exist in the internal table to ensure that this set
> is not empty. If `*` is used, however, this line must exist."

Probe 3 is built on exactly this. The node holds four rows whose parent chain leads
back to `R0`, and `R0` is *not itself a row* — the normal shape for a tree whose root
is a constant, a client, or a value that lives in the header table instead:

- `\_children+[ R0 ]` → walks the subtree.
- `\_children*[ R0 ]` → **empty**, because `R0` is not in `orgs`.

The *more inclusive* operator returned strictly fewer rows than the less inclusive one,
and then the probe inserts the `R0` row and runs both again so you can see the expected
relationship restored on your own system. Note also which key the doc names for that
lookup: "the primary table key", not the key the association was declared with. On a
node whose association runs on a secondary key, the `*` lookup is therefore described in
terms of a different key than the rest of the path.

One restriction on transitive use, verbatim because the statement list matters:

> "If the last mesh association in the mesh path is used transitively, it can only be
> used for single lines with `LOOP` and `FOR` or `DELETE` and `MODIFY`"

A transitive last hop is therefore not available as a mesh path *expression* and not
available to `INSERT`.

## 10. `USING KEY`, and the two condition forms that are not interchangeable

The key used to resolve an association is part of the **type**:

```abap
spfli TYPE t_spfli ASSOCIATION _sflight TO sflight
        ON carrid = carrid AND connid = connid
        USING KEY carrid_connid,
```

and leaving it out is a decision, not a default:

> "Without the addition `USING KEY`, the primary key is used to access the mesh node
> and that access is not always optimized."

The coverage rules are the ordinary internal-table ones, applied to the `ON`
condition:

| Key specified | `ON` condition must cover |
|---|---|
| sorted key, or primary key of a sorted table | "a left initial part of the key fields in the target table" |
| secondary hash key, or primary key of a hashed table | "all key fields in the target table" |

Two consequences. First, `USING KEY primary_key` forces the target to be ordered —
"If the primary key is specified, the target node must be a sorted table or a hashed
table" — so a standard-table node cannot be addressed that way. Second, the key name
"cannot be specified dynamically in a data object": this is a type-level decision,
and node and association names in a path are static too.

Now the part that catches people. The square brackets of an association take an
**additional condition**, and there are two different forms of it, split by *where
the path is used*:

| Form | Available in | May filter columns already in the `ON` condition? |
|---|---|---|
| `col1 = val1 col2 = val2` | mesh path **expressions** | **No** — "columns of the follow-on node of the mesh association that do not already occur in their `ON` condition" |
| `[USING KEY key] [WHERE log_exp]` | `LOOP`, `FOR`, `INSERT`, `MODIFY`, `DELETE`, `SET ASSOCIATION` | **Yes** — "These columns can also already be specified in the `ON` condition" |

So the `WHERE` you wrote in a `LOOP AT mesh_path` cannot be moved into a table
expression, the `col = val` form of a table expression is not available in a `LOOP`,
and the two disagree on whether you may re-filter an association column. Within the
statement form, `USING KEY` in the path **wins over** the type: "It overrides any
other `USING KEY` specifications in the definition of the mesh association" — and it
is accepted on its own, "for example, to use a table key with a different order of
key fields as in a table key specified in a mesh association".

Mixing `USING KEY` and `WHERE` has a rule worth reading twice: the equality
comparisons of the `WHERE` join the `ON` condition for the purpose of key
optimisation, but only the equality ones. "Further parts of the `WHERE` condition,
such as comparisons joined using `OR` or comparisons for properties other than
equality, are not required for optimized key access and work in the same way as only
specifying a `WHERE` condition as an additional condition" — i.e. they are applied as
a post-filter. That is the same two-stage shape as a `WHERE` on a secondary-key loop,
and the same performance surprise.

## 11. Appending one hop to a `LOOP` changes what the loop body may do

`LOOP AT mesh_path` is, in the doc's own word, "Essentially, the loop works like the
statement `LOOP AT itab` across a directly specified table". Essentially. Here is the
exception, and it is conditional on the *shape of the path*:

> "If only the initial mesh association is specified, the same rules apply when
> changing the last path node in the loop as when using `LOOP AT itab`. If a path
> extension is specified, the following additional restrictions apply:"
>
> - "No line can be deleted from the last path node."
> - "No line can be inserted into the last path node, unless a hash key is used."
> - "No component of the table key used can be changed."

Three restrictions that appear the moment you append `\_assoc2[ ]` to a path that
already worked. A loop that deletes rows as it goes — the most ordinary thing in the
world — compiles and runs with one hop and stops being legal with two, and the
diff is one bracketed token at the end of a line.

The complement is the genuinely dangerous permission in the same paragraph:

> "The entire internal table must never be replaced or deleted in the loop. Mesh nodes
> that are evaluated when path extensions are used before the last path node, however,
> can be modified as required."

The *intermediate* nodes of the path can be modified freely while the loop is
running. Not *should not*; they *can be modified as required*. Since the loop's
result set was computed by walking those nodes, modifying them mid-loop is permitted and its effect
on the remaining iterations is not described anywhere on the page. Treat that
sentence as a licence you do not want to exercise. See [Loop
Modification](../Loop%20Modification#readme) for the single-table rules this is layered
on top of.

`FOR ... IN mesh_path` is the expression form and loses three things:

> "Groupings and `FOR` expressions for groups, the addition `INDEX INTO`, and
> conditions outside of the mesh path cannot be specified here."

No `GROUP BY` over a mesh path — which is the aside the grouping note already carries
([Internal Table Grouping](../Internal%20Table%20Grouping#readme)) — no index, and no
`WHERE` outside the brackets. Everything selective has to go inside the path.

## 12. `INSERT` through a path extension multiplies

`INSERT ... INTO TABLE mesh_path` inserts into the last path node, and the number of
rows is not the number of rows you wrote:

> "For each line in `line_spec` or for each line in a table to be inserted, the same
> number of lines is created as described by the result. If the mesh path contains
> only the initial mesh associations, one line is created. In the case of path
> extensions, multiple lines can be created."

> "The number of lines to be inserted is the number of lines specified in `lin_spec`
> multiplied by the number of lines described in result."

The association columns are filled in for you, from the path rather than from your
work area:

> "If the mesh path contains path extensions, each of these columns is filled with the
> value described by the result of the preceding mesh association."

Which is the feature: one `INSERT` statement adds a default item to every order the
path selected, with the order key already set. It is also the trap, because the same
statement with one fewer hop inserts exactly one row, and `sy-subrc` cannot tell the
two apart. Probe 5 prints the row count before and after and the rows it created,
asserting no particular number — read what your kernel did rather than what this note
claims.

Two details follow from the auto-filled columns:

> "When `INITIAL LINE` is used to specify an initial line in `line_spec`, only those
> components remain initial that are not specified in the `ON` condition."

`INSERT INITIAL LINE` into a mesh path is therefore *not* an initial line. And the
`result` addition (`ASSIGNING`, `REFERENCE INTO`) is only available when exactly one
row can be inserted — "If the variant `LINES OF` is not used" and "The mesh path
contains only the initial mesh association" — so the moment the statement can
multiply, you lose the handle on what it produced.

## 13. `MODIFY` skips the columns you would expect it to write

With no `TRANSPORTING`, `MODIFY mesh_path FROM wa` modifies all columns

> - "that are not in the `ON` condition of the mesh association used,"
> - "that are no part of the primary key of the last path node, if the table is a
>   sorted table or a hashed table."

So the association columns in your work area are **ignored, silently**. That is
correct and desirable — writing them would move the row out from under the path that
found it — but it means a work area built by a helper method, or a round-tripped row
from another node, cannot be used to *re-link* a row. Probe 4 sends a work area in
which every column differs from the stored row and prints what survived.

Then the inversion. `TRANSPORTING`, which everywhere else in ABAP *narrows* what a
statement writes, here *widens* it:

> "The `TRANSPORTING` addition can also be used to modify columns that are specified
> in the `ON` condition of the mesh association used."

Being explicit buys you the ability to break the link. The primary-key exclusion is
not liftable the same way — "no columns can be specified that are part of the primary
key of the last path node if the table is a sorted table or hashed table" — and the
general rule stands over everything: "No key fields of primary or secondary table
keys in the last path node can be overwritten."

Note the precision of "the mesh association used". In probe 4 the last node's
`agencyid` column is in the `ON` condition of a *different* association of the same
mesh, which is not the one in the path, so it is transported like ordinary payload.
The exclusion is per-path, not per-type.

## 14. The one missing word

Both `MODIFY` and `DELETE` have two forms that differ by the word `TABLE`, and SAP's
own hint is the same sentence on both pages:

> "It should be noted that the addition `TABLE` is highly significant for directly
> specified internal tables, as in `DELETE`, and distinguishes different variants of
> statements from each other."

| Statement | Rows affected |
|---|---|
| `DELETE TABLE mesh_path table_key.` | "Deletes exactly one line from the follow-on node of an initial mesh association" |
| `DELETE mesh_path.` | "All lines from the last path node described by the result of the mesh path are deleted." |
| `MODIFY TABLE mesh_path FROM wa ...` | "Modifies exactly one line" |
| `MODIFY mesh_path FROM wa ...` | "All lines in the last path node that are described by the result of the mesh path are modified." |

One word between *this row* and *every row the association reaches*. Probe 6 runs the
multi-row `DELETE` against a carrier with three flights and prints the three-row
delete that one statement performed.

The single-row forms have a second trap on top, and it is the sort that survives code
review because the `ON` condition is *right there in the type*:

> "Columns of the follow-on node that are listed in the `ON` condition but are not
> part of the table key used are always ignored in this variant. This means that the
> line to be modified cannot be determined beyond the bounds of the table key."

`DELETE TABLE` says the same with a sharper edge — those columns are "either forbidden
or ignored in this variant" — and the selection rule is:

> "Here, only those fields of the `ON` condition are respected that are also key
> fields."

So an association whose `ON` condition is more selective than the table key it uses
loses the extra selectivity in these two statements, and what is left of it picks
"the first line found". Add the supporting rules:

- `WITH TABLE KEY` must supply exactly the key fields the `ON` condition does *not*
  cover, and "No key fields can be specified that are already covered by the `ON`
  condition."
- `FROM wa` for `DELETE TABLE` is accepted and ignored when the `ON` condition is
  already complete: "The addition `FROM wa` can be specified, but is ignored."
- For `MODIFY TABLE`, the missing key fields come from the work area instead: "the
  missing key fields are taken from the associated components of the work area `wa`".

The demo deliberately runs only the multi-row `DELETE`. The `TABLE` variant's syntax
depends on how much of the table key the `ON` condition happens to cover, which the
page describes in three branches, and I did not want an unverifiable form of the
statement in a file nobody can compile here. The sentences above are the doc's.

## 15. `SET ASSOCIATION` — the statement that works one node back

Everything else in this note operates on the last path node. One statement does not:

> "The result is used in statements and expressions for using mesh paths (with one
> exception)" ... "The exception is statement `SET ASSOCIATION`, which works with the
> second last path node."

What it does is fill in the linking columns without naming them:

> "The statement takes columns in the second last path node of the mesh path that are
> specified as `scomp` in the `ON` condition of the mesh association starting with
> this node and sets these columns to values that are determined by the additions on
> the right side. The content of the last path node is ignored."

> "Using the statement `SET ASSOCIATION`, mesh association-relevant components can be
> set in structures and mesh nodes, without needing to know the component names."

That is the one piece of the mesh feature that genuinely removes duplicated knowledge
from your code: building an item row that points at a header without the item-building
code knowing which columns the link uses. If the mesh definition changes, this code
does not.

The two value additions differ by one word and want work areas of **different line
types** — this is the detail to double-check every time:

| Addition | `wa` must have the line type of | Takes the components named in the `ON` condition as |
|---|---|---|
| `... = wa` | the **last** path node | `tcomp` (target side) |
| `... LIKE wa` | the **second last** path node | `scomp` (start side) |
| `... INITIAL` | — | sets `scomp` to its "type-dependent initial value" |

Semantically: `= wa` means *link this row to that row*; `LIKE wa` means *link this
row the way that sibling is linked* — "key values in an instance of an entry node of
a mesh association are set as they are in a different instance of the same node".
In a header/item model the two line types are unrelated, so swapping the additions is
a type error and you find out at once. In a model where the two nodes happen to share
a line type — a self-association, or two nodes over the same DDIC structure — both
forms accept the same work area and only the result differs.

One syntactic rule, because it is easy to trip over: the last association exists only
to name the columns, so "the last association cannot contain any additional
conditions" and "The square brackets `[ ]` for the mesh association of the last path
extension must be empty."

## 16. So when is a mesh worth it?

Honest summary, after all of the above:

**Use one when** the relationship is referenced in many places and the model is
unstable (the type becomes the single place the join condition lives); when you need a
recursive walk over a self-referencing internal table (`+`, section 9 — this is the
feature with no cheap alternative in ABAP); or when `SET ASSOCIATION` lets you build
rows without hard-coding the link columns (section 15).

**Do not bother when** you have one header and one item table and two loops, because the
mesh type declaration is longer than the code it saves; when a node's line type needs an
internal table or a reference inside it, because section 1 forbids that outright; or
when the mesh would cross a method signature that other code depends on, because section
4 makes every later declarative tweak a breaking change.

**Never assume** a mesh path behaves like the join it resembles. The two differences
that produce wrong answers rather than syntax errors are the single-row table
expression (section 6) and the deduplicating path extension (section 8).

One last thing worth knowing: SAP ships a non-trivial worked example.

> "The program `DEMO_MESH_PACK` demonstrates an application based on meshes, which
> analyses the repository objects in packages. All the possible uses of meshes are
> demonstrated and can be specifically analyzed in the debugger."

That, plus the executable examples linked from each of the pages in Sources below, is
the fastest way to see the statements of sections 11 to 15 run on a real system.

## Sources

All ABAP keyword documentation, release 8.16, base
`https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/`:

- [`Meshes`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_MESHES.html)
- [`TYPES, BEGIN OF MESH mesh_type`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPTYPES_MESH.html)
- [`TYPES, association`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPTYPES_MESH_ASSOCIATION.html)
- [`Meshes - mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH.html)
- [`Meshes - _assoc[ ... ]`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_ASSOC.html)
- [`Meshes - [ ... cond ]`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_ASSOC_COND.html)
- [`Meshes - Result of Mesh Paths`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_RESULT.html)
- [`Meshes - Result of the Initial Mesh Association`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_RESULT_INIT_ASSOC.html)
- [`Meshes - Result of a Path Extension`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_RESULT_CHAINING.html)
- [`Meshes - Using Mesh Paths`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_USAGE.html)
- [`Meshes - Mesh Path Expressions`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_PATH_EXPRESSION.html)
- [`LOOP AT mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_LOOP.html)
- [`FOR ... IN mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_FOR.html)
- [`INSERT mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_INSERT.html)
- [`MODIFY mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_MODIFY.html)
- [`DELETE mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_DELETE.html)
- [`SET ASSOCIATION mesh_path`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_SET_ASSOCIATION.html)
- [`mesh type` (glossary)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENMESH_TYPE_GLOSRY.html)

And one older page, for the naming-convention point in section 3 only:

- [`TYPES - association`, release 7.40](https://help.sap.com/doc/abapdocu_740_index_htm/7.40/en-US/abaptypes_mesh_association.htm)

## Related notes in this repository

- [Internal Table Keys](../Internal%20Table%20Keys#readme) — the primary/secondary key machinery every `USING KEY` rests on
- [Internal Table Grouping](../Internal%20Table%20Grouping#readme) — the `GROUP BY` that a mesh-path `FOR` cannot have
- [Set Operators](../Set%20Operators#readme) — the other place where appending one line changes what the lines above it returned
- [Loop Modification](../Loop%20Modification#readme) — the single-table rules the mesh-loop restrictions are layered on
- [CORRESPONDING Operator](../Corresponding%20Operator#readme) — the way across an incompatible mesh type
- [CDS Associations](../CDS%20Associations#readme) — the same word, on the database, with cardinality and a real join
- [SQL Hierarchies](../SQL%20Hierarchies#readme) — the database answer to what `+` does in memory
- [Internal Table Keys](../Internal%20Table%20Keys#readme) and [Sorting & Deduplication](../Sorting%20and%20Deduplication#readme) — where duplicate rows normally come from and go
- [Field Symbols](../Field%20Symbols#readme) — `<mesh>-rnode` as a path root
- [Runtime Type Services](../Runtime%20Type%20Services#readme) — what RTTI makes of a mesh type's associations
- [Table Memory](../Table%20Memory#readme) — the cost of the nodes a mesh does not copy

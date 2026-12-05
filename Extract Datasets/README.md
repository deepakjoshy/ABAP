# Extract Datasets — the `-2147483648` That Silently Becomes 0, the Group Key That Comes From a Different Statement Than Your `SORT`, and the Dataset You Cannot Empty

Before internal tables could be sorted cheaply, grouped with `GROUP BY` or nested
inside one another, ABAP had a different container for the job of
reading many rows of several different shapes, sorting them once and printing them
as a hierarchy: the **extract dataset**. Six statements — `FIELD-GROUPS`,
`INSERT ... INTO`, `EXTRACT`, `SORT`, `LOOP`, `AT` — plus two pseudo-fields,
`sum( )` and `cnt( )`.

Every page of the family now closes with the same sentence:

> *"Extracts are obsolete. Internal tables should be used instead."*

So why write this up? Because the statements still compile, they are still sitting in
classic report programs that somebody has to change, and **almost nothing in this
family fails loudly**. There are no catchable exceptions anywhere in it — every
mistake is either an uncatchable short dump or, worse, a silently wrong number. Three
things in particular will cost you a day:

- a `-2147483648` in the wrong field group comes back out of the dataset as **`0`**,
  with no exception, no `sy-subrc` and no dump;
- `AT NEW f` builds its group key from the order of a **different statement** than
  the `SORT BY` you wrote, so a block named after one field breaks on another;
- there is exactly **one** dataset per program, it **cannot be emptied**, and the
  first `SORT` or `LOOP` **seals** it for the rest of the internal session.

The rest of this note is in roughly the order the surprises arrive:

- what the container actually is, and the three limits that shape every program
  using it (section 1);
- `header`: the field group whose declaration silently rewrites all the others
  (section 2);
- `INSERT` registers **pointers**, `EXTRACT` reads them — so the row is a snapshot
  taken somewhere else entirely (section 3);
- the lock: a field group is additive **only until its first `EXTRACT`** (section 4);
- the three things `INSERT` refuses, one of them silently (section 5);
- **the integer minimum that becomes 0** (section 6);
- the hexadecimal-`0` family: three separately documented rules that all come from
  one implementation decision (section 7);
- `SORT`: the prerequisite, the **two competing key orders**, and the fact that it
  is unstable by default (section 8);
- `AT NEW` / `AT END OF`: where the group key really comes from (section 9);
- `AT fg1 WITH fg2` — the one thing here that internal tables genuinely cannot do
  (section 10);
- `sum( )`, `cnt( )`, and the two variable names you can never use with offsets
  again (section 11);
- the seal, and why a two-pass program cannot use extracts at all (section 12);
- what `LOOP` writes into, and what it leaves stale (section 13);
- where field groups are forbidden outright (section 14);
- the runtime-error catalogue, because that is your only diagnostic (section 15);
- what to use instead, field by field (section 16).

Runnable companion: [`ydj_extract_dataset_demo.abap`](ydj_extract_dataset_demo.abap)
— one dataset, one sort, one loop, zero database access, and every observation above
printed from a single pass (because, per section 12, a single pass is all a program
gets).

---

## 1. One dataset, no type, no delete

The definition is unusual enough to read twice:

> *"An extract dataset, or extract for short, is a dataset in the internal session of
> an ABAP program that is not handled as a data object and therefore has no data
> type."*

It has no name. You never declare it, you cannot pass it, and you cannot type a
parameter with it — and since it is explicitly outside the type concept, there is no
type description object for RTTS to hand you either. The glossary is blunter still
— it is a *"Structured unnamed dataset of an ABAP program"* and *"Not part of the
ABAP type concept for"* data types and data objects. Everything you can do to it,
you do with the six statements, and the statements address it implicitly.

Three properties follow, and together they constrain the shape of any program built
on it:

**One per program.**

> *"There is only one extract dataset for each ABAP program."*

Not one per field group, not one per procedure. If two unrelated parts of a report
both want an extract, they are sharing it.

**No way to empty it.**

> *"The content of the extract dataset cannot be deleted explicitly."*

There is no `CLEAR`, no `FREE`, no `REFRESH` — nothing to clear, since it is not a
data object. The `EXTRACT` page puts the lifetime plainly: the rows *"cannot be
deleted explicitly and are persisted for as long as the internal session of the
program."* A report that builds an extract and is then called again in the same
session does not get a fresh one.

**It is not bounded by memory in the way an internal table is.**

> *"If the size exceeds 500 KB, it is stored in a file in the operating system."*

> *"Sizes of up to 2 GB (and larger for 64-bit processors) are practicable."*

This was the original selling point: an extract could outgrow the roll area because
it spilled to disk. It is also the origin of the six file- and
directory-related runtime errors in section 15 — an extract can fail for reasons that
have nothing to do with your ABAP and everything to do with the file system of the
application server.

The one genuine structural advantage over an internal table:

> *"Unlike internal tables, the individual lines can have different structures."*

> *"The exact structure of each line is not determined until the program is executed"*

A heterogeneous, row-typed dataset. Today you would model that with a deep internal
table or a hierarchy of structures; when these statements were designed, you could
not.

---

## 2. `header` is not just another field group name

`FIELD-GROUPS` declares the row types:

> *"Each field group represents the name of a row structure of the extract dataset."*

> *"Any number of field groups can be created in a program."*

and one of the names is reserved. `header` is predefined, and declaring it changes
every other field group in the program:

> *"it automatically becomes the initial part of all remaining field groups of the
> program and its components form the standard sort key of the extract dataset"*

The `INSERT` page says the same from the other side — `header` is *"a predefined name
of a special field group whose components are automatically a part and a key of all
other field groups"*.

So `header` is doing three jobs at once:

1. it is a row prefix, prepended to every row type;
2. it is the default sort key;
3. it is the **only** place a group-break field or a sort field may live
   (sections 8 and 9).

Two consequences that catch people:

**A field group you never gave a field to is not empty.**

> *"to which no fields are explicitly added still contains the field of the special
> field group"*

`FIELD-GROUPS: header, fg_bare.` with no `INSERT ... INTO fg_bare` still produces
rows — rows consisting of exactly the `header` components. The demo relies on this:
`fg_bare` is never given a field and its rows still arrive carrying `gv_seq` and
`gv_airline`.

**Every row type carries all of `header`, meaningful or not.** If `header` contains a
date and one of your row types has no date, that row type still has the date column,
holding whatever the variable happened to contain. SAP's own example in the keyword
documentation deals with this by stuffing a deliberate placeholder in before
extracting:

```abap
LOOP AT spfli_tab INTO spfli_wa.
  sflight_wa-fldate = '--------'.
  EXTRACT flight_info.
```

(Three lines verbatim from the `EXTRACT` page's example, with the surrounding loop
omitted. `'--------'` is not a date; it is a marker.)

That line is not decoration. `sflight_wa-fldate` is a `header` component, so the
`flight_info` rows carry it whether or not a flight date means anything for a route
row — and it participates in the sort. Writing a visible marker is the documented
workaround, and it tells you how leaky the abstraction is.

---

## 3. `INSERT` registers pointers; `EXTRACT` reads them

This is the single most important mechanical fact, and it is easy to read past:

> *"The components of a field group are pointers to data objects whose content is
> appended to the extract dataset as a line"*

`INSERT gv_a gv_b INTO fg_x.` does not move any data. It records *which data objects*
a row of type `fg_x` is made of. The values are read later, by `EXTRACT`:

> *"appends the current content of the fields that were previously included with the
> statement"*

So the row is a snapshot of named global variables, taken at the moment `EXTRACT`
runs. Three practical results:

- `INSERT` can run before the variables hold anything useful — the demo issues every
  `INSERT` while all four variables are still initial, and the rows still come out
  full;
- there is no work area and no `INTO` clause. You fill the **global variables**, then
  `EXTRACT`. A helper method that builds a row must write to globals, which is why
  the demo's `add_route( )` and `add_leg( )` assign `gv_*` rather than returning a
  structure;
- changing a variable between two `EXTRACT`s changes the second row and not the
  first. Obvious once stated, and a reliable source of off-by-one-row bugs in loops
  that `EXTRACT` conditionally.

`EXTRACT` without a field group name is not a no-op:

> *"the field group header is added implicitly"*

so a bare `EXTRACT.` appends a `header`-only row. If you meant `EXTRACT fg_detail.`
and dropped the name, you get a valid row of the wrong type rather than a syntax
error.

---

## 4. A field group is additive — but only until its first `EXTRACT`

> *"Additional components can be added to a field group until the first corresponding
> line with EXTRACT is appended to the extract dataset."*

Several `INSERT` statements may target the same field group, from different
processing blocks, and they accumulate. Then the first `EXTRACT` for that group
freezes it:

> *"An INSERT statement for an already extracted field group raises an uncatchable
> exception."*

Runtime error `INSERT_INTO_LOCKED_FIELD_GROUP`. Note *uncatchable*: there is nothing
to wrap in `TRY`.

`header` is stricter, and for a reason you can derive from section 2 — it is part of
every row type, so it must be frozen as soon as *anything* is extracted:

> *"components can only be added to the field group header until a field group of the
> program is extracted because it is a part of all field groups"*

The `EXTRACT` page states the same rule as a hint, and the matching runtime error has
its own name, `EXTRACT_HEADER_NOT_UNIQUE` — *"The field group HEADER was modified
after EXTRACT was used to extract records."*

The practical rule: **build all field groups completely, in one place, before the
first `EXTRACT` in the program.** The documentation effectively says so:

> *"it is best to declare field groups only in the global declaration part of a
> program"*

— its stated reason being that `INSERT` only accepts global data objects anyway
(section 5). The demo keeps all three `INSERT` statements in a single
`build_field_groups( )` method that runs before anything else, which is the only
layout that is safe against this rule.

---

## 5. The three things `INSERT` refuses — one of them silently

> *"A list of global flat data objects"*

Three ways to violate that, with three different levels of feedback:

**Local data objects — uncatchable dump.**

> *"Specifying local data objects raises an exception."*

Runtime error `EXTRACT_INSERT_LOCAL_DATA`. This is why the demo's four variables are
global even though only one local class reads them: a `DATA` statement inside the
method would compile and then dump at the `INSERT`. Note that field groups declared
inside a procedure are legal but almost useless —

> *"Field groups that are declared in procedures are only visible there."*

— a field group visible only inside a subroutine, whose components must nonetheless
be program-global data.

**Data references — uncatchable dump.**

> *"Specifying a data reference raises an uncatchable exception."*

> *"but not dereferenced data references"*

So you cannot feed an extract from a dynamically created data object. Combined with
*flat*, this rules out strings, internal tables and object references as components.
An extract row is a flat record of global scalars.

**An unassigned field symbol — nothing at all.**

Field symbols *are* allowed, and this is where the silence is:

> *"A field symbol is ignored if no data object is assigned to it."*

Not an error, not a warning, not a `sy-subrc`. The component is simply **not part of
the field group**. A generic routine that does
`ASSIGN (lv_name) TO <fs>. INSERT <fs> INTO header.` and does not check `sy-subrc`
after the `ASSIGN` builds a field group with a missing column, and every downstream
sort and group break silently uses a shorter key than you think. The same rule and
the same silence appear again in `SORT ... BY <fs>` and in `AT NEW <fs>` (sections 8
and 9) — and in both of those a field symbol pointing at the *wrong* object is an
uncatchable exception, while one pointing at *nothing* is ignored. See
[Field Symbols](../Field%20Symbols#readme) for why `ASSIGN` failing quietly is the
normal case rather than the exception.

---

## 6. The headline: `-2147483648` goes in and `0` comes out

One sentence on the `EXTRACT` page, with no emphasis and no explanation:

> *"with the minimum value -32768, -2147483648, or -9223372036854775808 are set to
> the value 0 when extracted to the field group"* `header`

The three numbers are the minimum values of `s`, `i` and `int8` — confirmed by the
built-in numeric types page, which gives `s` as *"-32,768 to +32,767"*. So:

| field type | value extracted into `header` | value read back by `LOOP` |
|---|---|---|
| `s` | `-32768` | `0` |
| `i` | `-2147483648` | `0` |
| `int8` | `-9223372036854775808` | `0` |
| any of them | any other value | unchanged |

**What this means in practice.** It is not a rounding error and it is not a
conversion error. It is one specific value per type, silently replaced by a value
that is not merely wrong but is the *neutral* value — so it does not look wrong.
`sum( )` over a group containing such a row is too high by exactly 2^31, and there
is no indication anywhere that anything happened: no exception class exists in this
family, `EXTRACT` sets no `sy-subrc`, and nothing is written to ST22.

Worse, the *sort position* may well be unaffected, which removes the one symptom
you might have noticed. A substituted `0` in an integer field is all zero bytes,
and by section 7 those sort in front of other entries — which is roughly where the
true minimum value belonged anyway. So the row can appear in the right place while
carrying the wrong number.

**Scope of the rule as documented.** The sentence says *"when extracted to the field
group"* `header`. It says nothing about a field of the same type sitting in a
non-`header` field group. Two readings are available — that `header` is named because
it is the sort key and the substitution exists to keep the key encoding usable
(section 7 makes that reading attractive), or that `header` is named loosely and the
rule is about extraction generally. **The documentation does not resolve this, and it
cannot be settled from the documentation alone, so this note does not claim an
answer.** The safe engineering rule is the same either way:

> Never put a value that can legitimately reach the minimum of its integer type into
> an extract dataset. If a field is genuinely signed and unbounded, carry it as a
> packed number (`p`) instead — `p` is not named in the rule at all — or do not use
> an extract.

Note how narrow the blast radius looks and how wide it is. `i` is the default integer
everywhere in ABAP; `-2147483648` is what you get from a subtraction that overflows
in the negative direction, from a sentinel chosen as the most negative
representable number, and from `cl_abap_math`-style minimum constants. Any of
those reaching a `header` component is a silent `0`.

The demo makes the value by arithmetic rather than by writing a literal —
`gv_seq = -2147483647.` then `gv_seq = gv_seq - 1.` — so there is no question about
how the literal itself would have been typed, prints it immediately before `EXTRACT`,
and prints it again when the `LOOP` reads the row back. The two numbers do not match.

---

## 7. The hexadecimal-`0` family

Three rules, on three different pages, never linked to each other by the
documentation:

**(a) In the sort, hex `0` sorts first.**

> *"Here, components containing hexadecimal 0 are placed in front of other entries."*

and the page's own warning about it:

> *"If components with the content hexadecimal 0 are placed in front of other
> entries, this can lead to unexpected behavior when sorting numeric data types."*

**(b) In a group break, hex `0` does not count at all.**

> *"Components whose content is hexadecimal 0 are not included as a group break
> criterion."*

**(c) And, from section 6, one specific numeric value per integer type is rewritten
to `0` on the way in.**

Read together, these look very much like three visible symptoms of one invisible
decision: the dataset appears to encode an absent component as hexadecimal
zero, which means a component whose *legitimate* content is hexadecimal zero is
indistinguishable from an absent one. That is offered as a reading, not as
documented fact — the keyword documentation never explains the mechanism. What is
documented, and what you need, is the behaviour:

- a character field containing `cl_abap_char_utilities`-style null bytes, or an `x`
  field of zeros, sorts before everything else regardless of what you intended;
- **worse**, such a field is skipped as a group-break criterion, so `AT NEW f`
  simply does not break on those rows. Your group-level totals quietly merge two
  groups into one. There is no diagnostic;
- the warning about numeric data types in (a) is the tell: the sort compares
  numeric components *"according to their value"*, but the hex-`0` rule is applied
  to the component's representation, so a numeric component can be pulled out of
  value order.

Practical rule: **keep `header` to character and numeric fields with ordinary,
non-zero-byte content.** If a key component can be all-zero-bytes, the sort order and
the group breaks are both unreliable, and both fail quietly.

---

## 8. `SORT`: a prerequisite, two competing key orders, and no stability

`SORT` here is the same keyword as the internal-table sort with the table left out,
which the documentation flags as a hazard rather than a convenience:

> *"The only difference between the syntax of the statement SORT for the extract
> dataset and the statement SORT for internal tables is that no internal table is
> specified."*

> *"Regardless of this, the two should not be confused with one another."*

In a program that has both, `SORT lt_tab BY f.` and `SORT BY f.` differ only by the
presence of the table name, and do entirely different things.

**The prerequisite.** `SORT` requires `header`:

> *"and is therefore a component of all field groups"*

Without it, runtime error `SORT_NO_HEADER` — *"The field group HEADER is not
defined."* An extract you never intend to sort does not need `header`; one you do,
does.

**Key order, implicit form.** With no `BY`:

> *"the extract dataset is sorted by the components of the field group"* `header`

and the order is the order you built `header` in:

> *"The priority of sorting is based on the order in which the components are
> inserted into the field group"* `header`

So the sort key of a bare `SORT.` is determined by `INSERT` statements that may be
pages away, possibly in several different processing blocks.

**Key order, explicit form.** With `BY`, that reverses:

> *"sorting is not done by field group"* `header`

> *"The sort order depends on the order in which the components"* are specified

So `SORT BY b a.` sorts by `b` then `a`, whatever order `header` was built in. **This
is the fact that makes section 9 a trap**: the explicit `BY` order governs the sort
and *not* the group key, so after `SORT BY b a.` the dataset is in `b, a` order while
`AT NEW` still works in `header` order.

**What may appear in an explicit key.** Only `header` members:

> *"or field groups that contain only fields of field group"* `header`

Violating it is `SORT_FIELD_NOT_IN_HEADER` — *"The field group HEADER does not
contain a sort criterion."* You therefore **cannot sort by a field that belongs to
only one row type**, which is the central design constraint of the whole feature: all
sorting and all grouping happens on the common prefix. Note also the permitted
alternative — you may name a *field group* in the sort key, but only one *"that
contain only fields of field group"* `header`; combined with section 2, that means in
practice only a field group you added nothing to.

**The 50-field cap.**

> *"The number of fields to be used for sorting is limited to 50."*

Runtime error `SORT_EXTRACT_TOO_MANY_FIELDS` — *"More than 50 sort criteria."*

**Unstable by default.** This one matters more here than for internal tables:

> *"Sorting is unstable by default, which means that the relative order of rows that
> do not differ in their sort keys is not preserved when they are sorted, and can
> change when a sort is performed multiple times."*

In an extract, rows of *different row types* routinely share identical `header`
values — a route row and its leg rows, for example, agree on carrier and connection
by construction. So ties are the normal case, not an edge case, and the `WITH`
addition in section 10 is a test on physical adjacency. **`AT fg1 WITH fg2` without
`STABLE` is a coin flip.** SAP's own processing example writes `SORT STABLE.` for
exactly this reason, and the demo uses `SORT BY gv_airline gv_seq STABLE.`

**`AS TEXT`.** Without it, character components sort *"according to their binary
representation"*; with it, by the *"locale of the current text environment"*. On a
non-text-like field it is a dump, `SORT_AS_TEXT_EX_BAD_TYPE`. One quirk worth
knowing: *"If AS TEXT is specified after a field group, the addition only affects the
text-like components of this group."* See
[Sorting and Deduplication](../Sorting%20and%20Deduplication#readme) for the
binary-vs-locale question in its modern form, which is identical.

---

## 9. `AT NEW` / `AT END OF`: the group key comes from `INSERT`, not from `SORT BY`

The definition of a group level:

> *"the beginning or end of a group of lines with the same content in the component"*
> `fieldi` *"and in the component left of"* `fieldi`

> *"The content of these components determines the group key."*

The positional rule is the same one internal tables have: `AT NEW f` breaks when
**`f` or any component to the left of `f`** changes, not when `f` alone changes. If
that is new to you, read
[Control Level Processing](../Control%20Level%20Processing#readme) first; it covers
the internal-table version, including the `*`-filling and the `ON CHANGE OF` trap,
and this section only covers what is **different** for extracts.

What is different is where *"left of"* is measured. The field must be a `header`
component —

> *"must be part of the field group"* `header`

— and `header`'s component order is the order its `INSERT` statements ran in
(section 8). So:

> **The `AT NEW` group key is the prefix of `header` in `INSERT` order. The `SORT BY`
> clause has no influence on it whatsoever.**

For internal tables these cannot diverge: the group key is the prefix of the row
structure, and you sort the same table by the same component names, so the ordering
statement and the structure are at least visible together. For extracts the two
orders live in **different statements, usually in different processing blocks**, and
nothing checks that they agree.

**SAP's own example makes them disagree.** From the keyword documentation's group
level processing example — the declarations, the two ordering statements and the
two `AT NEW` blocks are its own; the trailing comments are added here:

```abap
DATA: t1 TYPE c LENGTH 4,
      t2 TYPE i.
FIELD-GROUPS header.
...
INSERT t2 t1 INTO header.      "header order: t2, then t1
...
SORT BY t1 t2.                 "sort order:   t1, then t2
LOOP.
  AT NEW t1. ... ENDAT.        "group key: (t2, t1)
  AT NEW t2. ... ENDAT.        "group key: (t2)
```

Read the two `AT NEW` blocks against the `INSERT`, not against the `SORT`:

- `AT NEW t2` has group key **`(t2)`** — `t2` is the leftmost `header` component, so
  nothing is left of it;
- `AT NEW t1` has group key **`(t2, t1)`** — because `t2` sits to the left of `t1` in
  `header`, even though the `SORT` named `t1` first.

The block named after the field you sorted by *first* is the one with the *compound*
key. The names invert the structure.

**The two failure modes.** The demo builds `header` as `gv_seq, gv_airline`, sorts
`BY gv_airline gv_seq STABLE`, and gets both:

- **`AT NEW gv_airline` fires more often than there are airlines.** Its key is
  `(gv_seq, gv_airline)`, so it breaks whenever `gv_seq` changes too. `LH` appears
  with `gv_seq = 1` and `gv_seq = 2`, so the block runs **twice for LH**. A
  per-airline header gets printed twice; a per-airline counter gets reset
  mid-airline.
- **`AT NEW gv_seq` misses an airline change entirely.** Its key is `(gv_seq)` alone.
  In the demo's data the last `LH` row and the first `UA` row both have
  `gv_seq = 2`, so the block is **silent at the `LH` -> `UA` boundary**. Rows from two
  carriers land in the same group level.

Both are plausible-looking output. Neither raises anything.

**`AT END OF` is the mirror image**, same key, same hazard, and it is the one that
corrupts totals rather than headings, because `sum( )` and `cnt( )` are filled there
(section 11).

**Arrangement.** Syntactically you are almost unconstrained:

> *"It is possible, from a syntax point of view, to arrange AT control structures in
> any order and to nest them, however effective group level processing is usually
> only achieved by the arrangement above."*

The arrangement the documentation means is: `AT FIRST`, then the field-group blocks,
then `AT NEW` outermost-key-first, then the ordinary row statements, then
`AT END OF` innermost-key-first, then `AT LAST` — and *"not nested"*. The demo uses
exactly that layout. Anything else compiles and misbehaves.

Two more details:

- statements in the loop body that are not inside any `AT` block *"are executed in
  each loop pass"* — the ordinary case;
- a field symbol may be used for the field, with the same split as section 5: an
  unassigned one means *"the specification is ignored"*, while one pointing at a
  non-`header` object is an uncatchable exception. An `AT NEW <fs>.` that silently
  degrades to having no criterion at all is about the quietest possible bug in a
  group-level report.

And the sentence that tells you how this was meant to be used:

> *"In one very common case, the extract dataset is sorted exactly by the group key."*

That is the configuration in which none of the above bites: build `header` in exactly
the order you want to group, then use a bare `SORT.` with no `BY` at all, so the two
orders cannot drift apart. **If you are maintaining an extract-based report, the
cheapest safety improvement available is deleting the `BY` clause** — provided
`header` is already in the right order, which section 8 tells you how to check.

---

## 10. `AT fg1 WITH fg2` — the one thing internal tables cannot do

> *"A line that was appended to the extract dataset using the statement"*
> `EXTRACT fg1`

and with the addition:

> *"If the WITH addition is specified, the next line must be defined by the field
> group"* `fg2`

Two distinct capabilities, neither of which has an internal-table equivalent:

**`AT fg1.`** — this row is of row type `fg1`. Trivial-sounding, but it is the only
way to branch on row *type*, which is the whole point of a heterogeneous dataset.
With internal tables you would carry a discriminator column and `CASE` on it; here
the row type is structural.

**`AT fg1 WITH fg2.`** — this row is of type `fg1` **and the physically next row is
of type `fg2`**. That is a one-row lookahead. It is how a classic report prints a
header line only when detail lines actually follow it, in a single pass, without
buffering. The modern equivalent needs either a nested table or an index-based peek
at `lt_tab[ sy-tabix + 1 ]`.

Three things to know before relying on it:

- it is a test on **physical adjacency after sorting**, so it is at the mercy of the
  unstable default sort (section 8). Use `STABLE`;
- the doc says *"the next line must be defined by the field group"* `fg2` — a single
  specific field group, not a list, and there is no negated form;
- `AT fg1.` and `AT fg1 WITH fg2.` are independent blocks and **both** fire on a row
  that satisfies both. The demo gives `UA` a route row with no leg row after it, so
  you can see `AT fg_route` fire while `AT fg_route WITH fg_leg` stays silent.

---

## 11. `sum( )`, `cnt( )`, and two variable names you lose forever

For every numeric `header` component, `sum(f)` exists automatically, *"of the same
data type as"* the field; for every component, `cnt(f)` exists, of *"data type i"*,
and both *"are created automatically"*. You do not declare them.

**Where they are valid.**

> *"can be accessed only within a"* `LOOP`

and they are filled by `AT END OF` and `AT LAST`. Outside those two blocks — in the
row body, in `AT NEW`, in `AT FIRST` — the documentation does not promise a value.

**What they mean.** `sum(f)` holds *"the total of the values of"* `f` within the
current group level or the whole dataset. `cnt(f)` holds *"the number of different
values that"* `f` had — a distinct count, not a row count. Note the typing
requirement on `cnt`: the useful case is fields *"are fields with a non-numeric data
type of the field group"* `header`.

Because the group level is the section-9 group level, `cnt( )` inherits the key-order
trap directly. In the demo, `cnt(gv_airline)` inside `AT END OF gv_seq` reports **2**
for `gv_seq = 2`, because that group level spans `LH` and `UA`. The number is
correct; what it counts is not what the code appears to ask for.

**The prerequisite that is easy to skip.** Both pages carry the same warning:

> *"are accessed without first sorting the extract dataset, an uncatchable exception
> can be raised"*

Note the wording: the exception *"can be raised"*, not *is* raised. So an unsorted
extract plus `sum( )` may dump, or may produce a number. This is the worst possible
contract: a test that happens not to dump is not evidence that the code is correct.

**And the one that will outlive extracts entirely.** This is pure syntax, and it
applies to any program in the system, not just ones using extracts:

> *"No substring access sum(len) can be made on a data object called sum without an
> explicit offset specification."*

> *"The compiler always interprets an offset specified like this as a field for an
> extract dataset."*

The `cnt( )` page carries the identical sentence for `cnt`. So **`sum` and `cnt` are
names you cannot combine with offset/length access.** Given a variable named `sum`,
`sum(4)` does not mean *the first four characters of* `sum` — the compiler reads it
as the extract pseudo-field for a field called `4`. Write `sum+0(4)` and it works,
because that is *"an explicit offset specification"*.

That is a real, current-day footgun in a language where `total(3)` and `name(10)` are
everyday idioms. Two reserved shapes, documented only on two obsolete pages. The
derived rule is simply: **do not name a variable `sum` or `cnt`.** The compiler will
not warn you; it will quietly parse your substring as something else.

Both pages also add: *"No customizing include may be specified for"* the field *"if
it is empty."*

---

## 12. The seal: why a two-pass program cannot use an extract

Both reading statements end the writing phase. `SORT`:

> *"The statement SORT also completes the structure of the extract dataset."*

> *"Executing the statement EXTRACT after executing the statement SORT raises an
> uncatchable exception."*

and `LOOP`:

> *"A LOOP loop simultaneously ends the construction of the extract dataset."*

with the same consequence — `EXTRACT` after `LOOP` and *"an uncatchable exception is
raised"*. One runtime error covers both: `EXTRACT_AFTER_SORT/LOOP`.

And inside the loop you may do neither:

> *"In addition, it is not possible to process the extract dataset using either LOOP
> or SORT within a LOOP block."*

> *"LOOP blocks that read the extract dataset must not be nested."*

`LOOP_WITHIN_LOOP` and `SORT_WITHIN_LOOP` respectively.

So the lifecycle is strictly **declare -> insert -> extract\* -> sort? -> loop\***,
and it is one-way. Combine that with section 1 — one dataset per program, no way
to empty it, persists for the whole internal session — and the limits are:

- a program can build the dataset **once**;
- it can sort it **once** meaningfully (a second `SORT` after a `LOOP` is not
  documented as legal and the unstable default makes repeated sorting reorder ties
  anyway);
- it can read it as many times as it likes, but **never nested, and never while
  adding**;
- a report that must process two independent batches in one session cannot use an
  extract for both. Not merely inadvisable — impossible.

This is also why the demo is a single pass rather than a set of independent probes.
That was not a stylistic choice; the feature does not permit the alternative, and the
inability to write a multi-scenario demo is itself the clearest statement of the
constraint.

---

## 13. What `LOOP` writes into — and what it leaves stale

> *"In each loop pass, the statement LOOP assigns the content of the components from
> the current line of the extract dataset to the data objects that make up the field
> group of the line."*

Read that carefully, because of what it does **not** say.

There is no work area. `LOOP` writes **back into the global variables** that the
field group was built from in section 3. The same variables you used to fill the
dataset are the ones the read pass clobbers — so a value you still needed after the
build phase is gone by the second loop pass. This is the extract equivalent of
looping into the structure you are still reading from, except it is unavoidable.

And it assigns only the components *"that make up the field group of the line"*.
Nothing is said about the other field groups' fields, and nothing clears them. So on
a row of type `fg_leg`, a variable belonging only to `fg_route` holds **whatever the
previous `fg_route` row left in it**.

For the nested-report pattern this is a feature: after `AT fg_route` has set the city,
every following `fg_leg` row still has the right city available without carrying it
in the key. That is precisely how these reports were written. But it means:

- a row type that is **not** part of that hierarchy reads stale, wrong values — the
  demo's `fg_bare` row prints a city and a note left over from the previous carrier;
- the correctness of the inherited value depends entirely on the **sort order**
  putting the parent row first, which depends on `STABLE` (section 8). An unstable
  sort can put the leg rows before their route row, and the inherited city is then
  silently the *previous group's*;
- there is no way to distinguish a stale field from a current one, and there is no
  indicator that would let you. The only defence is the section-2 placeholder
  trick: write a visible marker into fields that do not apply before extracting.

`sy-subrc` after `ENDLOOP` is the one thing here that behaves conventionally:
`0` = *"The loop was run at least once."*, `4` = *"The loop was not run at all."* An
empty extract is `4`, not a dump.

Exits work as expected — `EXIT` leaves the loop, `CONTINUE` and `CHECK` skip to the
next pass. See [Program Flow Control](../Program%20Flow%20Control#readme).

---

## 14. Where field groups are forbidden

> *"Field groups cannot be defined in class pools or interface pools."*

> *"The FIELD-GROUPS statement is forbidden in class pools or interface pools and in
> the methods of local classes of other programs."*

> *"In global classes, no field groups can be defined or processed."*

So the entire feature is unavailable to object-oriented ABAP: a global class can
neither declare a field group nor run `INSERT`, `EXTRACT`, `SORT` or `LOOP` against
one. This, on its own, is sufficient reason that no new code should use extracts —
the feature cannot cross into the half of the language everything is written in now.

The one permitted bridge, repeated on four pages:

> *"In methods of local classes of programs other than class pools, the statement
> INSERT is possible for globally defined field groups."*

A *local* class inside an executable program, function pool, module pool or
subroutine pool may use the program's global field groups. That is the shape SAP's
own examples use and the shape the demo uses: global `DATA` and `FIELD-GROUPS`, logic
in a local class method, called from `START-OF-SELECTION`. The overview page confirms
it from the other direction: field groups cannot be defined in class pools, yet
*"Their extract dataset, however, can be processed in methods of local classes of
other programs."*

Where `FIELD-GROUPS` is allowed: *"the global declaration part of an executable
program, a function pool, a module pool, or a subroutine pool, as well as in the
subroutines and function modules"* — with the procedure-local visibility caveat from
section 5.

---

## 15. The runtime-error catalogue

There are no exception classes. This list is the entire diagnostic surface, so it is
worth knowing by sight — in a legacy report, the dump name tells you which rule you
broke immediately.

| Runtime error | Cause as documented |
|---|---|
| `EXTRACT_INSERT_LOCAL_DATA` | *"Local data is not allowed in field groups."* |
| `INSERT_INTO_LOCKED_FIELD_GROUP` | `INSERT` after rows of that field group were extracted |
| `EXTRACT_HEADER_NOT_UNIQUE` | *"The field group HEADER was modified after EXTRACT was used to extract records."* |
| `EXTRACT_AFTER_SORT/LOOP` | *"EXTRACT after SORT or LOOP"* |
| `EXTRACT_TOO_LARGE` | *"Total data length of a record to be extracted (including HEADER fields) is too big."* |
| `EXTRACT_FIELD_TOO_LARGE` | *"Too much length of a single field is occupied."* |
| `EXTRACT_BUFFER_NO_ROLL`, `EXTRACT_NO_ROLL_OLD_KEY` | *"Not enough roll memory to create the extracts."* |
| `EXTRACT_FILE_PTR_NOT_EMPTY`, `EXTRACT_INIT_DIR_EXTRACT`, `EXTRACT_INIT_FILEMASK_INVALID`, `EXTRACT_INIT_FILEMASK_TOO_LARG`, `EXTRACT_INIT_FN_EXTRACT` | *"Problems when creating the extract dataset master file."* |
| `EXTRACT_OPEN_EXTRACTFILE_OPEN` | *"Error when opening the external dataset file."* |
| `SORT_NO_HEADER` | *"The field group HEADER is not defined."* |
| `SORT_FIELD_NOT_IN_HEADER` | *"The field group HEADER does not contain a sort criterion."* |
| `SORT_EXTRACT_TOO_MANY_FIELDS` | *"More than 50 sort criteria."* |
| `SORT_AS_TEXT_EX_BAD_TYPE` | *"A sort field with the explicit addition AS TEXT is not text-like."* |
| `SORT_WITHIN_LOOP` | *"It is not possible to use SORT in a loop across an extract dataset."* |
| `SORT_EXTRACT_INDEX_NO_ROLL` | *"Insufficient memory space."* |
| `LOOP_WITHIN_LOOP` | *"Nested loop across an extracted dataset."* |

Note the nine file-, directory- and memory-related entries — six of them about the
spill-to-disk file, three about memory. An extract that works on a developer laptop
volume of data can dump in production for reasons that are not in your code at all
— a full or misconfigured file system on the application server. That risk simply
does not exist for an internal table, which is a strong practical argument on top of
the obsolescence.

Not in the table, because they produce no error at all: the silent integer-minimum
substitution (section 6), the ignored unassigned field symbol (section 5), the
hex-`0` group-break skip (section 7), and stale fields from other field groups
(section 13). **Those four are the ones that will actually cost you the day.**

---

## 16. What to use instead

Mapping each extract capability onto current ABAP:

| Extract feature | Modern replacement |
|---|---|
| heterogeneous rows (`FIELD-GROUPS`) | a deep structure with a discriminator field, or one internal table per row type |
| `header` as a shared prefix | a key sub-structure included in every row type |
| `EXTRACT` | `APPEND` / `INSERT` into an internal table |
| `SORT` / `SORT BY` | [`SORT itab BY ...`](../Sorting%20and%20Deduplication#readme) — stable on request, no `header` prerequisite, sortable by any component |
| `LOOP.` / `AT NEW` / `AT END OF` | [`LOOP AT ... GROUP BY`](../Internal%20Table%20Grouping#readme), which makes the group key an explicit expression instead of a positional prefix |
| `AT FIRST` / `AT LAST` | `sy-tabix = 1` / comparison against `lines( )`, or the `GROUP BY` first/last members |
| `AT fg1 WITH fg2` | a nested internal table, or `lt_tab[ sy-tabix + 1 ]` |
| `sum( )` / `cnt( )` | `REDUCE`, or `SUM` inside a `GROUP BY` loop |
| spilling past 500 KB to disk | package-wise processing — see [Mass Data Processing](../Mass%20Data%20Processing#readme) |
| persisting between programs | [Data Clusters](../Data%20Clusters#readme) (`EXPORT`/`IMPORT`) or a real table |

`LOOP AT ... GROUP BY` is the specific answer to section 9's trap: the group key is
written out as an expression in one place, so there is no second statement for it to
disagree with.

### Rules of thumb

1. **Do not write new code with extracts.** They are unavailable in global classes
   (section 14), which ends the discussion for anything modern.
2. **When maintaining one, read `header` first.** Find every
   `INSERT ... INTO header` in the program, in execution order. That list *is* the
   sort key and *is* the group-key order. Nothing else tells you.
3. **Then check whether `SORT BY` agrees with it.** If it does not, every `AT NEW`
   and `AT END OF` in the program means something other than its name (section 9).
   If `header` is already in the intended order, deleting the `BY` clause removes the
   whole class of bug.
4. **Add `STABLE` to any `SORT` in a program that uses `AT ... WITH ...` or relies on
   inherited values from a parent row type** (sections 8, 10, 13). Ties between row
   types are the normal case here.
5. **Audit `header` for integer fields that can reach their type minimum**
   (section 6) and for components that can hold hexadecimal zero (section 7). Both
   fail silently.
6. **Never name a variable `sum` or `cnt`**, anywhere in the system (section 11).
7. **Build all field groups in one place, before the first `EXTRACT`** (section 4) —
   and keep every component global and flat (section 5).
8. **Do not treat the absence of a dump as a pass.** Four of this feature's defects
   produce no diagnostic whatsoever, and on an unsorted dataset `sum( )` is
   documented only as something where an uncatchable exception *"can be raised"*.

---

## Sources

ABAP keyword documentation, AS ABAP release 7.58. Note that the `latest`
documentation host now serves a JavaScript application shell rather than the page
content, so these links are pinned to the 7.58 static pages, which are the newest
that still serve readable HTML.

- [Obsolete Extracts (overview)](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenabap_extracts_extended.htm)
- [`FIELD-GROUPS`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapfield-groups.htm)
- [`INSERT, field_group`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapinsert_fg.htm)
- [`EXTRACT`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapextract.htm)
- [`SORT, Extract`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapsort_extract.htm)
- [`SORT, sort_key`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapsort_key.htm)
- [`LOOP, Extract`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abaploop-.htm)
- [`AT, Extract`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapat_extract.htm)
- [`sum( )`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapsum_extract.htm)
- [`cnt( )`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapcnt.htm)
- [Built-In Numeric Types](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenbuiltin_types_numeric.htm) (for the integer value ranges in section 6)
- Examples: [Extracts, Processing](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenextract_at_abexa.htm) | [Extracts, Group Level Processing](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenextract_group_abexa.htm) | [Extracts, cnt and sum](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenextract_sum_abexa.htm)

## Related notes in this repository

- [Control Level Processing](../Control%20Level%20Processing#readme) — `AT NEW` / `AT END OF` / `SUM` for **internal tables**. Read it first; section 9 here only covers what differs for extracts
- [Internal Table Grouping](../Internal%20Table%20Grouping#readme) — `LOOP AT ... GROUP BY`, the modern replacement that makes the group key an explicit expression instead of a positional prefix
- [Sorting and Deduplication](../Sorting%20and%20Deduplication#readme) — `SORT itab`, `STABLE`, and the binary-vs-`AS TEXT` question in its current form
- [Field Symbols](../Field%20Symbols#readme) — why an unassigned field symbol is the normal case, which is what makes sections 5, 8 and 9 quiet rather than loud
- [Mass Data Processing](../Mass%20Data%20Processing#readme) — package-wise processing, the modern answer to the 500 KB spill-to-disk behaviour in section 1
- [Data Clusters](../Data%20Clusters#readme) — `EXPORT`/`IMPORT`, for the case where you wanted the dataset to outlive the program
- [List Processing](../List%20Processing#readme) — the classic list output these reports were written to produce
- [Numeric Arithmetic](../Numeric%20Arithmetic#readme) — the integer value ranges whose minimum values section 6 is about
- [Program Flow Control](../Program%20Flow%20Control#readme) — `EXIT`, `CONTINUE` and `CHECK`, the three exits permitted inside the extract `LOOP`

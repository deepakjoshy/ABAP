# ABAP SQL In-Memory Engine & Database Hints — the component every bypasses-the-buffer aside is really about, the `DISTINCT` that costs a round trip, and the hint list that is empty and strictly checked

Several notes in this repository contain a sentence like *this statement bypasses the
table buffer* or *this cannot be processed by the ABAP SQL in-memory engine*. They are
all pointing at the same component, and in each of them it was an aside rather than
the subject. This note is the aside's home.

The ABAP SQL engine is the part of the runtime that decides **where your `SELECT`
actually runs**:

> "Part of the ABAP runtime framework that processes ABAP SQL statements. ABAP SQL
> statements are either processed by the ABAP SQL interface and passed to the standard
> database of the AS ABAP or by the ABAP SQL in-memory engine."

The in-memory half can read exactly two things: database tables that are **in the
table buffer**, and **internal tables** addressed with `SELECT ... FROM @itab`. For
everything else the statement goes to the database.

That sounds like an optimisation detail. It is not, because the same decision has two
completely different consequences:

- On a **buffered database table**, a statement the engine cannot handle still works.
  You just silently pay a database round trip for a read you thought was free. A
  performance regression with no visible symptom.
- On an **internal table**, there is no buffer to fall back to — the *data* has to
  travel instead. With one internal table it is shipped to a temporary table on the
  database. With two, SAP's words: *"The statement cannot be executed and a syntax
  error or a catchable exception occurs."*

So one added keyword is a slow afternoon in the first case and a **build failure** in
the second — and it is the same keyword, in the same clause, with nothing in the
syntax to mark the difference.

What bites, in roughly the order it bites:

- the three outcomes when the engine declines, and why only one of them is loud
  (section 1);
- **the one-internal-table rule**: how many internal tables you may name is not a
  syntax rule at all, it is a function of whether the engine can run the statement —
  so adding `SUM( )` to a working three-table `WITH` makes it a syntax error, and SAP
  ships that exact example (section 2);
- the same internal table **twice counts as two** (section 3);
- the supported-expression list is **short and position-sensitive**, and the two
  closest-looking functions in ABAP SQL — `DIV` and `DIVISION` — fall on opposite
  sides of it (section 4);
- the restriction list, where the entries that catch people are `DISTINCT`,
  `GROUP BY` and — remarkably — **your unit test's own mocking framework** (section 5);
- the engine evaluates expressions with *database* semantics, not the semantics of the
  ABAP around them, so `-7 DIV 3` is **-2** inside a `SELECT` and **-3** one line later
  in plain ABAP — and for two decimal types it matches *neither* (section 6);
- `%_HINTS`: the `db` prefix decides who even reads the hint, the buffer path reads
  only the `ABAP` hints, **there are no `ABAP` hints**, and naming one anyway is an
  error — while a wrong hint for a real database is ignored, or raises only at
  runtime (section 7);
- the `FROM @itab` row-type rules, where a **standard key** costs you a warning and a
  silently unused key (section 8);
- what the database path needs before it works at all — FDA, a database that supports
  it, and two different pragmas (section 9).

Runnable demo: [`ydj_sql_engine_demo.abap`](ydj_sql_engine_demo.abap) — five probes,
**zero database table access**, no locks, no `COMMIT WORK`. Every probe runs entirely
on the application server against internal tables built from literals, which is itself
the point: the demo is a program the in-memory engine executes end to end.

---

## 1. One refusal, three outcomes

When the engine cannot process a statement, SAP lists what happens next. The three
cases are worth reading as three *different* kinds of bug:

> "When accessing buffered database tables in the table buffer, the buffer is bypassed
> and the ABAP SQL statement is converted to database-specific SQL, passed to the
> database and used for the actual database tables."

Silent. Correct results, worse performance. This is the case the Table Buffering note
catalogues from the buffer side.

> "If only one internal table is accessed in the ABAP SQL statement, the data of the
> table can be passed to a temporary table in the database before the query is
> actually executed. Only the columns that are to be accessed are transported."

Also silent at runtime, and the direction of travel is the surprise: this is not a
read *from* the database, it is a **write to it**. Your internal table is uploaded so
the database can join it. Note the escape hatch SAP adds immediately:
*"This option is not supported by all databases."*

> "If more than one internal table is accessed in the ABAP SQL statement, their content
> cannot be passed to the database. The statement cannot be executed and a syntax error
> or a catchable exception occurs."

Loud — *sometimes*. A syntax error **or** a catchable exception means the same
mistake surfaces at activation when it is statically visible and at runtime when it is
not, for example behind a dynamic `FROM` clause.

The only documented early-warning signal is a syntax check warning, and it is narrower
than you would hope:

> "If it is known statically that data is required on the database, a syntax check
> warning occurs that can be hidden by the pragma `##itab_db_select`."

The `FROM @itab` page words the same warning with an extra condition:

> "If it is known statically that the statement cannot be processed by the ABAP SQL
> in-memory engine and if no database tables are accessed in the statement, a syntax
> check warning occurs that can be hidden by the pragma `##itab_db_select`."

Read that second formulation carefully: *and if no database tables are accessed in the
statement*. The join of an internal table with a real database table — which
**always** transports the internal table, since the engine cannot do those joins —
would not meet that condition. The two pages therefore do not agree, and SAP's own
example of exactly that join nevertheless carries `##itab_db_select` — so the safe
reading is the first formulation, and the pragma is a sign that the author knew where
the data was going.

---

## 2. How many internal tables you may name is not a syntax rule

This is the headline. The limit is stated plainly:

> "Only one internal table can be passed to the database for an ABAP SQL statement."

and then immediately made conditional:

> "Multiple internal tables can be specified only if the ABAP SQL statement can be
> processed by the ABAP SQL in-memory engine."

So the number of internal tables a statement may address is **decided by the
capability lists in sections 4 and 5**, not by anything local to the `FROM` clause. The
practical consequence is a class of edit that no reviewer reads as risky: you add an
aggregate, a `UNION`, a `DISTINCT`, a `GROUP BY` — something about the *result* — and a
`FROM` clause you did not touch becomes illegal.

SAP ships both halves of this as executable examples, which is a fair sign it bites
real people.

**With `UNION`** (`ABENABAP_SQL_ENGINE_ITAB_ABEXA`):

> "Because of the usage of `UNION`, the ABAP SQL statement `WITH` can be processed on
> the database only and it is not possible to address more than one internal table
> within the statement, even if it is the same statement: The second `WITH` statement
> produces a syntax error."

**With `SUM`** (`ABENABAP_SQL_ENGINE_RESTR_ABEXA`):

> "Since the aggregate function `SUM` cannot be processed by the ABAP SQL in-memory
> engine, the `WITH` statement must be processed on the database."

> "The last `WITH` statement accessing three internal tables is not allowed."

Three internal tables and a `SUM` is a syntax error. Drop the `SUM` and the same three
are governed only by whether the engine can run what is left. Nothing in the `WITH`
clause changed either way.

A useful way to hold it: **`FROM @itab` is only cheap while the whole statement stays
inside the engine.** The moment any part of the statement needs the database, the
engine stops being an optimisation and starts being a *constraint on your `FROM`
clause*.

The mirror-image rule for mixed statements:

> "Generally, only one internal table can be accessed together with database tables
> within one ABAP SQL statement. All multiple accesses are obtained using joins or
> subqueries which are currently not supported by the ABAP SQL in-memory engine."

> "Currently, the access to multiple internal tables within one ABAP SQL statement is
> restricted to joins of internal tables. No database table can be accessed in the same
> statement in this case. Only one internal table can be accessed together with
> database tables."

Which gives two clean, non-overlapping shapes, and no third option:

| Shape | Who runs it | Allowed |
|---|---|---|
| *n* internal tables, no database table, engine-processable statement | in-memory engine | yes |
| 1 internal table + database tables | database (itab transported) | yes |
| *n* internal tables + a database table | — | no |
| *n* internal tables, statement not engine-processable | — | no |

And when the engine *does* take the statement, the restrictions stop:

> "If an ABAP SQL statement can be processed by the ABAP SQL in-memory engine, there are
> no further restrictions for internal tables accessed with `SELECT ... FROM @itab` and
> database tables with the buffering type full buffering."

---

## 3. The same internal table twice counts as two

Worth its own section because it is the one that looks like a bug report:

> "The above rule about accessing only one internal table in an ABAP SQL statement that
> is processed on the database currently means that even the same internal table cannot
> be accessed more than once within one statement."

A self-join on an internal table, or two subqueries over the same one, in a statement
that has to go to the database: refused. The counter is on *accesses*, not on tables.

The documented way out is a CTE:

> "As a workaround, the access to an internal table can be placed in a common table
> expression that then can be accessed multiple times in following subqueries."

Which reads oddly next to section 5 — subqueries are *not* engine-processable, CTEs
are the documented exception — so the workaround is to spend the single permitted
access once and then re-read it from the CTE on the database side.

---

## 4. The supported list is short, and position is part of it

> "The evaluation of SQL expressions as well as the execution of built-in functions as
> operands of such expressions is not fully supported by the ABAP SQL in-memory engine
> and must be processed partly on the database."

What the engine *can* evaluate, with the promise attached:

> "Their use in read accesses (even nested) does not lead to the bypassing of table
> buffering and does not cause the transport of an internal table accessed with
> `FROM @itab` to the database"

| Category | Engine-processable |
|---|---|
| Numeric functions | `ABS`, `CEIL`, `DIV`, `FLOOR`, `MOD` |
| String functions | `CONCAT`, `CONCAT_WITH_SPACE`, `LEFT`, `LENGTH`, `LOWER`, `RIGHT`, `UPPER`, `SUBSTRING` |
| Null-value function | `COALESCE` — *"(in the `SELECT` list only)"* |
| Case distinctions | `CASE` — *"(in the `SELECT` list only)"* |
| Aggregates | `MAX`, `MIN`, `SUM` — *"(in the `SELECT` list only)"* |
| Aggregate, standalone | `COUNT( * )` — *"(in the `SELECT` list only)"* |
| Elementary expressions, arithmetic expressions | yes |

Two things to notice.

**First, the absences are more interesting than the presences.** From the DDIC numeric
function table, where a column marks engine support explicitly, `DIVISION` and `ROUND`
are **not** engine-processable. So:

```abap
" stays in the engine - buffer intact, itab not transported
SELECT carrid, connid, div( fltime, 60 ) AS hours FROM spfli

" leaves the engine - buffer bypassed, or itab shipped to the database
SELECT carrid, connid, division( fltime, 60, 2 ) AS hours FROM spfli
```

`DIV` and `DIVISION` differ by a rounding argument and by *where the whole statement
executes*. Likewise absent: `AVG`, and any `COUNT` that is not standalone `COUNT( * )`.

**Second, the parentheticals and the closing sentence disagree in tone.** Each of
`COALESCE`, `CASE`, the aggregates and `COUNT( * )` is marked *"(in the `SELECT` list
only)"*, and then the section ends:

> "The expressions and functions can be used in both `SELECT` lists and in `WHERE`
> clauses."

The safe reading — and the only one consistent with both sentences — is that the
general statement covers the unparenthesised entries (elementary expressions,
arithmetic, the numeric and string functions) while the per-entry restriction wins for
the four that carry it. If you need `CASE` or `COALESCE` in a `WHERE` clause over a
buffered table, assume the buffer is gone and measure.

One more thing the engine changes, which is easy to get wrong in a `CATCH`:

> "If a catchable exception is raised when an SQL expression is processed by the ABAP SQL
> in-memory engine, it is wrapped by the class `CX_SY_OPEN_SQL_DB` and can be handled
> using this class. The attribute `PREVIOUS` of the associated exception object is then
> given the name of the original exception class."

So an exception raised while the engine evaluates an SQL expression does not reach you
as the class the same operation would raise outside SQL. It arrives wrapped, and the
name of the class you were expecting is in `PREVIOUS`.

---

## 5. The restriction list, and the three entries nobody expects

The whole list is worth reading once in the source (linked below). These are the
entries that change how you write code.

**`DISTINCT` and `GROUP BY`.** Listed flatly:

> "Additions `DISTINCT` and `FOR UPDATE`."

> "The `GROUP BY` clause and therefore the `HAVING` clause too."

One word. `SELECT DISTINCT` on a fully buffered table is a database round trip; the
same read without `DISTINCT`, deduplicated afterwards in ABAP, is not. And since
`GROUP BY` is out while `SUM` in the `SELECT` list is in, the engine can aggregate a
whole table but not per key — a grouped total over a buffered table always leaves the
server.

**Your own test framework.** This is the entry worth knowing:

> "Use of the class `CL_OSQL_REPLACE` during a unit test."

The ABAP SQL test double framework makes the statement under test
non-engine-processable *while the test runs*. So the execution path exercised by the
test is, by construction, not the execution path production takes: the test runs on
the database against injected test data, where production may run in the engine
against the buffer. Anything in section 6 that differs between the two is therefore
invisible to that test. That is not an argument against the framework — it is an
argument for not using a unit test as evidence about *where* a statement executes.

**An explicit `CONNECTION` for a secondary connection:**

> "Use of a secondary connection specified explicitly using the addition `CONNECTION`.
> If specified, a standard connection or a service connection can be processed by the
> ABAP SQL in-memory engine."

Note the asymmetry: writing `CONNECTION` explicitly is harmless for the standard and
service connections and disqualifying for a secondary one.

The remainder, condensed — each of these forces the database:

| Element | SAP's wording, abbreviated |
|---|---|
| Subqueries | *"except those used as common table expressions in the statement `WITH`"* |
| `WITH` | *"if access to database tables is involved"* |
| `JOIN` | *"if access to database tables is involved"* — itab-only joins are fine |
| `GROUPING SETS` | not processable |
| `UNION`, `INTERSECT`, `EXCEPT` | not processable |
| Replacement objects | *"Access to a table or view for which a replacement object is defined."* |
| CDS table function, CDS scalar function | not processable |
| Hierarchy data | CDS hierarchies and the hierarchy functions |
| `CLIENT SPECIFIED` | *"if the client column is not specified in a `WHERE` condition"* |
| SQL expressions | everything not in section 4's list |
| Mixed-type comparisons in `WHERE` | see below |

The `JOIN` and `WITH` entries are each stated twice, once as a prohibition and once as
a carve-out, and the carve-out is the same both times:

> "`JOIN` expressions if access to database tables is involved. The ABAP SQL in-memory
> engine can process joins where only internal tables are accessed with `FROM @itab`."

> "The statement `WITH` if access to database tables is involved. The ABAP SQL
> in-memory engine can process the statement `WITH` if only internal tables are
> accessed with `FROM @itab` within the complete statement."

*Only* internal tables, and for `WITH`, *within the complete statement* — one
database-table read in one CTE moves the whole statement, including the parts that
touch no database table.

And the condition that is a type rule in disguise:

> "Comparisons between different types except the following cases: Both operands have
> numeric types except `DF16_DEC` or `DF34_DEC`; both operands are character-like;
> both operands have the type `RAW` with the same length."

So comparing a `RAW(16)` to a `RAW(8)`, or a numeric column to a character-like one,
in the `WHERE` clause of a buffered read, quietly moves the read to the database. Type
cleanliness in a `WHERE` condition has a performance dimension here that it does not
have anywhere else in ABAP.

---

## 6. The engine runs SQL semantics, not ABAP semantics — and for two types, not even SQL's

The equivalence promise is explicit, and it is about *database* semantics, not ABAP
semantics:

> "The ABAP SQL in-memory engine produces the same results as if the ABAP SQL
> statements were processed on the database"

> "When an SQL expression is processed by the ABAP SQL in-memory engine, the same
> results are produced as on the database and not as in the corresponding ABAP
> evaluation."

That second sentence is the one to internalise. The engine is **ABAP's own process
running SQL's rules**. It is not a shortcut that evaluates your expression the way the
surrounding ABAP would. Four documented consequences:

**1. `DIV` and `MOD` do not mean what the ABAP operators mean.** Same spelling,
different arithmetic, taken from two different tables in the keyword documentation:

| `expr1` | `expr2` | SQL `DIV` | SQL `MOD` | ABAP `DIV` | ABAP `MOD` |
|---|---|---|---|---|---|
| 7 | 3 | 2 | 1 | 2 | 1 |
| -7 | 3 | **-2** | **-1** | **-3** | **2** |
| 7 | -3 | -2 | 1 | -2 | 1 |
| -7 | -3 | **2** | **-1** | **3** | **2** |

> "In the SQL function `DIV`, the amounts of the arguments are divided and then the
> sign is assigned (positive if the arguments have the same signs and negative if they
> have different signs)."

> "Accordingly, the result of `MOD` can be negative, so that multiplying the result of
> `DIV` by `expr2` plus the result of `MOD` produces the value of `expr1`."

> "The ABAP operator `MOD`, on the other hand, only produces positive results."

Both pairs satisfy *div* x *expr2* + *mod* = *expr1* — check -2 x 3 + -1 and -3 x 3 + 2,
both -7. They differ in which way the division rounds, because the ABAP `MOD` is never
negative and the SQL one is free to be. Neither is wrong, and any negative operand
makes them disagree — which the demo prints for
all four sign combinations, with no database anywhere in the program. Section 4 lists
`DIV` and `MOD` as engine-processable, so this divergence is live *inside your
application server*, not something that only happens on a remote database.

**2. `SSTRING` loses its trailing blanks.**

> "Operands of the type `SSTRING` that do not have trailing blanks on the database,
> unlike in ABAP."

and, for internal tables specifically, even when nothing is transported:

> "Data with the type `string` declared using a reference to the built-in dictionary
> type `SSTRING` is handled like text fields with fixed lengths in which trailing
> blanks are ignored."

> "The data in the internal tables is handled like data on the database even if it is
> not transported to the database"

That last quote is the general principle, and it is the opposite of the intuition that
*it never left ABAP, so ABAP rules apply*.

**3. `DECFLOAT16` is calculated as itself, not as `decfloat34`.**

> "Calculations for built-in type `DECFLOAT16` are done with the respective arithmetic.
> The ABAP calculation type for `decfloat16` is `decfloat34` in contrast."

**4. `DF16_DEC` and `DF34_DEC` are the one documented hole in the promise.**

> "When calculating with the built-in types `DF16_DEC` and `DF34_DEC`, the ABAP SQL
> in-memory engine uses the respective decimal floating point arithmetic, while the
> database uses packed number arithmetic. This can lead to different results."

Read that against the equivalence promise at the top of this section: for these two
types the engine and the database are documented to disagree, which means the result
depends on **which engine happened to run the statement** — and that, for a buffered
table, depends on buffer state and on whether some unrelated part of the statement
tripped section 5. A correctness difference gated on a performance decision.

Nulls, by contrast, are one place the engine is careful to match:

> "Null values of database tables stored in able buffer are handled as null values.
> They are not transformed to type-dependent initial values."

(*able buffer* is SAP's typo, left as-is.) The Null Values note covers what follows
from that.

---

## 7. `%_HINTS` — the prefix decides who reads it, and the buffer path reads an empty list

Where it may appear:

> "After the main query or subquery clauses of `SELECT` statements."

> "After the `WHERE` condition of the statements `UPDATE` and `DELETE`."

How it is written:

> "One or more database hints can be specified after `%_HINTS` as a blank-separated
> list in flat, character-like literals or host variables"

> "The addition `db` must be used in front of each database hint to specify the
> database system for which the hint is intended."

| Addition `db` | Database system |
|---|---|
| `ABAP` | ABAP SQL in-memory engine |
| `ADABAS` | SAP MaxDB |
| `AS400` | IBM System i (AS/400) |
| `DB2` | IBM DB2 |
| `DB6` | IBM DB2 UDB |
| `HDB` | SAP HANA database |
| `MSSQLNT` | Microsoft SQL Server |
| `ORACLE` | Oracle DB |
| `SYBASE` | Sybase ASE |

```abap
SELECT *
  FROM scarr
  WHERE carrid = 'LH'
  %_HINTS HDB 'INDEX_SEARCH'
  INTO TABLE @FINAL(result).
```

> "A database system can be specified more than once if there are multiple database
> hints for this system. The possible database hints are database-specific and may
> depend on the release of the database system."

Now the part that connects hints to the rest of this note:

> "If the ABAP SQL in-memory engine is used for accessing the table buffer or an
> internal table with `FROM @itab`, only the database hints listed behind `ABAP` are
> evaluated."

So on the two code paths this note is about, a carefully researched `HDB` hint is not
merely ineffective — it is **not read at all**. And the list of hints that *is* read:

> "Specifying any hint that is not listed in the above table leads to a syntax error
> or an exception."

> "In the current release, there are not yet any hints available for the ABAP SQL
> in-memory engine."

The table is empty. Both sentences are on the same page. Taken together: **every
`%_HINTS ABAP '...'` you can write today is a syntax error or an exception**, and the
one `db` value whose hints are strictly validated is the one with no hints to
validate.

The contrast with a real database is sharp:

> "Database hints specified as literals are also not evaluated until runtime. If the
> syntax is incorrect, they can cause exceptions at runtime or are ignored. In the
> strict mode as of ABAP release 7.65 only, statically known database hints are also
> checked statically."

and in that strict mode:

> "The syntax of one of the database hints specified after `%_HINTS` is checked, if
> possible."

*if possible* — and the check only exists for *statically known* hints, so a hint held
in a host variable is never checked at all. Which brings the escape character:

> "In the strict modes of the syntax check from ABAP release 7.40, SP05, the escape
> character `@` must be specified in front of a hint that is not specified as a
> literal."

> "An empty hint is ignored."

Then the warning labels, worth quoting in full because they are stronger than the tone
of most keyword documentation:

> "Database hints should only be used with extreme caution. For example, they can be
> used as a last resort to affect the optimizer of the database system when selecting a
> secondary index."

> "If database hints are used, they should generally be checked every time the database
> release or system configuration is changed."

> "A database hint usually only affects the part of an ABAP SQL statement for which is
> it specified. It does not usually affect the way a statement works, but may affect
> performance."

(The transposition in *for which is it specified* is SAP's, left verbatim.) Note the
two hedges in that last sentence: *usually* only affects the part it is written on, and
*usually* does not change behaviour. Neither is a guarantee.

**The `&`-delimited hints the internet recommends.** If you have ever been handed an
incantation between ampersands for a `FOR ALL ENTRIES` problem, this is the sentence to
know:

> "Database hints of the database interface are intended for internal use only. These
> are noted between `&` characters and are evaluated by the database interface before
> they are transferred to the database system."

*Intended for internal use only* — written by the people who implemented them. They are
not part of any contract that survives an upgrade.

**On the CDS side** the equivalent is an annotation rather than an addition:
`Consumption.dbHints[ ]`, scope `#VIEW`, type `String(1298)`, with the entire use-case
documentation being *"Set DB hints if you want to improve performance."*

---

## 8. `FROM @itab`: the row-type rules are engine rules

These are checked whether or not the statement ever reaches a database, because the
engine treats the internal table *as if* it were a DDIC table.

> "An alias name must be assigned to each internal table using `AS`."

> "A structured row type cannot contain any substructures."

> "No deep row types are allowed."

The one exception is the DDIC-typed string: an elementary row type or component may be
a `string` if it is declared by reference to `SSTRING` — with section 6's
trailing-blank consequence attached. Also excluded outright:

> "The internal tables cannot contain any columns declared with reference to the
> obsolete dictionary types `DF16_SCL` and `DF34_SCL`."

**Keys.** Two separate rules, and the second one is the trap:

> "The key fields of a primary table key in the internal tables must be contiguous
> columns that appear in the same order at the start of the row type."

> "The internal tables should have an explicitly defined primary key, which can also be
> empty. Generic primary keys and standard keys are not evaluated in reads and a syntax
> check warning occurs."

A standard key is what you get by *not* thinking about keys — `STANDARD TABLE OF ty`
with no `WITH` clause. Here it is worse than an empty key: it is not evaluated in reads
*and* it earns a warning, so `WITH EMPTY KEY` is strictly better than saying nothing.
And `ORDER BY PRIMARY KEY` needs a primary key to exist at all.

**Elementary row types** address their single column as `table_line`, with two rules
that only show up when you reach for modern syntax:

> "An inline declaration using `@DATA|@FINAL (...)` can only be made in the `INTO`
> clause if the column `table_line` of the result set is assigned an alias name using
> `AS`."

> "In internal tables with elementary row types, the name of the pseudo component
> `table_line` cannot be the name of a structure in ABAP."

```abap
" compiles
SELECT table_line AS val FROM @lt_vals AS v
  ORDER BY table_line INTO TABLE @DATA(lt_sorted).

" the same statement without AS val: no target type can be derived
```

and inside a CTE the rule tightens further — *the `SELECT` list cannot be `*`* (see the
Common Table Expressions note).

**Client handling** is the one that silently changes meaning:

> "Generally, the internal table `itab` is regarded as a client-independent table. The
> first column is not regarded as a client column, regardless of its data type."

An internal table of `scarr` rows still has `mandt` in position one, and `FROM @itab`
treats it as an ordinary column — *regardless of its data type*. Implicit client
handling is off unless you ask for it with `DECLARE CLIENT`.

**Dynamic `FROM` is the only route for generic types:**

> "If the `FROM` clause is specified statically, the internal tables cannot be a
> generically typed formal parameter, a generically typed field symbol or be specified
> by dereferencing a generically type data reference variable."

(*generically type* is SAP's, verbatim.) And one line for the strict-mode table:

> "If an internal table is used as a data source, the syntax check is performed in
> strict mode from ABAP release 7.69."

---

## 9. What the database path needs before it works at all

If a statement takes the transport-to-database route, three prerequisites apply that
have nothing to do with ABAP syntax.

> "As a prerequisite for passing data from an internal table to the database, FDA write
> access must be available and switched on, otherwise an exception occurs."

> "In an ABAP program, it is possible to use the method `USE_FEATURES` of the class
> `CL_ABAP_DBFEATURES` to check whether the current database system or a database system
> accessed using a secondary connection supports access to internal tables."

```abap
DATA(lv_supported) = cl_abap_dbfeatures=>use_features(
  requested_features = VALUE #( ( cl_abap_dbfeatures=>itabs_in_from_clause ) ) ).
```

> "The pragma `##db_feature_mode[itabs_in_from_clause]` can be used to hide a syntax
> warning from the extended program check indicating that data in the internal table is
> being passed to an invalid database. If such an attempt is made at runtime, a
> catchable exception of the class `CX_SY_SQL_UNSUPPORTED_FEATURE` is raised."

Two pragmas, two different purposes, easy to confuse: `##itab_db_select` suppresses
*your data is going to the database*, `##db_feature_mode[itabs_in_from_clause]`
suppresses *this database may not support that*. The first hides a design decision; the
second hides a portability risk whose runtime form is
`CX_SY_SQL_UNSUPPORTED_FEATURE`.

---

## 10. When `FROM @itab` is the right tool, per SAP

The feature is widely read as *SQL for internal tables*. SAP's own framing is
narrower:

> "The use of an internal table as a data source of `SELECT` is mainly intended for
> joins with data sources from the database."

> "An internal table as a data source of `SELECT` can be a potential alternative to the
> statements `READ TABLE` and `LOOP AT` in order to exploit ABAP SQL syntax that is not
> possible with the statements for internal tables."

> "The use of `SELECT` to access an internal table is usually less efficient than the
> statements for internal tables and should only be used in cases not covered by these
> statements."

So: not a faster `LOOP AT`, and not a prettier one either — *usually less efficient*.
The legitimate case is syntax that internal-table statements simply do not have, and
SAP's own example is a good one: iterating in an order no `LOOP AT` can produce,
because the sort key is a *function* of a column.

> "Such a loop is not possible with `LOOP AT itab`."

```abap
" case-insensitive iteration over ( 'B' ) ( 'a' ) ( 'A' ) ( 'b' )
SELECT * FROM @itab AS itab ORDER BY upper( table_line ) INTO @FINAL(wa).
  ...
ENDSELECT.
```

`UPPER` is in section 4's list, so this stays in the engine. That is the shape to copy:
**ABAP SQL syntax you cannot get otherwise, over data that never leaves the server.**

---

## Quick reference

| Question | Answer |
|---|---|
| What can the engine read? | Buffered database tables, and internal tables via `FROM @itab` |
| Not engine-processable, buffered table | Buffer bypassed, runs on the database, silent |
| Not engine-processable, 1 internal table | The accessed columns are transported to a temporary table |
| Not engine-processable, 2+ internal tables | Syntax error or catchable exception |
| How many internal tables may I name? | Any number if the engine can run it; otherwise exactly one |
| Does the same table twice count once? | No — *"even the same internal table cannot be accessed more than once within one statement"* |
| `DISTINCT`, `GROUP BY`, `HAVING`, `FOR UPDATE` | Not engine-processable |
| `UNION` / `INTERSECT` / `EXCEPT`, `GROUPING SETS` | Not engine-processable |
| Subqueries | Not engine-processable, *except* CTEs in `WITH` |
| Joins | Internal tables only; any database table involved moves the statement |
| Aggregates | `MAX`, `MIN`, `SUM`, standalone `COUNT( * )`, in the `SELECT` list; no `AVG` |
| `DIV` vs `DIVISION` | `DIV` in the engine, `DIVISION` not; likewise `FLOOR`/`CEIL` vs `ROUND` |
| Does the engine evaluate like ABAP? | No, like the database — `DIV`/`MOD` signs, `SSTRING` blanks, `DECFLOAT16` |
| Which `%_HINTS` are read on the engine path? | Only those behind `ABAP` |
| How many `ABAP` hints exist? | None — and naming one is a syntax error or an exception |
| Are database hints checked? | Literals only, in strict mode from 7.65, *"if possible"* |
| Hints between `&` characters | Database interface hints, *"intended for internal use only"* |
| CDS equivalent | `Consumption.dbHints[ ]`, scope `#VIEW` |
| Key to give a `FROM @itab` table | An explicit one; `WITH EMPTY KEY` beats a standard key |
| Is `mandt` a client column under `FROM @itab`? | No, unless you write `DECLARE CLIENT` |
| Pragma for *data goes to the database* | `##itab_db_select` |
| Pragma for *this database may not support it* | `##db_feature_mode[itabs_in_from_clause]` |
| Runtime exception if it does not | `CX_SY_SQL_UNSUPPORTED_FEATURE` |
| Exception from an SQL expression in the engine | Wrapped in `CX_SY_OPEN_SQL_DB`, original in `PREVIOUS` |

## Sources

All ABAP keyword documentation, release 8.16, base
`https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/`:

- [`ABAP SQL - ABAP SQL In-Memory Engine`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_INMEMENG.html)
- [`ABAP SQL In-Memory Engine, Supported SQL Expressions`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSQL_ENGINE_EXPR.html)
- [`ABAP SQL In-Memory Engine, Restrictions`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSQL_ENGINE_RESTR.html)
- [`ABAP SQL In-Memory Engine, Database Hints`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSQL_ENGINE_DBHINTS.html)
- [`ABAP SQL - Database Hints`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_DB_HINTS.html)
- [`SELECT, FROM @itab`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPSELECT_ITAB.html)
- [`ABAP SQL engine` (glossary)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_ENGINE_GLOSRY.html) and [`database hint` (glossary)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENDATABASE_HINT_GLOSRY.html)
- [`sql_func - Numeric Functions`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSQL_ARITH_FUNC.html) and [`DDIC - SQL Functions for Numeric Values`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENSQL_FUNCTIONS_NUMERIC.html) — the engine-support column, and the SQL `DIV`/`MOD` sign table
- [`arith_exp - Arithmetic Operators`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENARITH_OPERATORS.html) — the ABAP `DIV`/`MOD` sign table, for comparison
- [`ABAP SQL - Strict Mode in ABAP Release 7.65`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_STRICTMODE_765.html) and [`7.69`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_STRICTMODE_769.html)
- [`Consumption.dbHints`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCDS_710938603-_ANNO.html)

SAP's executable examples, which are the evidence for section 2:

- [`ABAP SQL In-Memory Engine, Multiple Internal Tables`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_ENGINE_ABEXA.html)
- [`ABAP SQL In-Memory Engine, Restrictions`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_ENGINE_RESTR_ABEXA.html) — the `SUM` case
- [`ABAP SQL In-Memory Engine, Restriction to One Internal Table`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENABAP_SQL_ENGINE_ITAB_ABEXA.html) — the `UNION` case

## Related notes in this repository

- [Table Buffering](../Table%20Buffering#readme) — the same component from the buffer's side: which additions bypass it, and the stale-data window
- [Common Table Expressions](../Common%20Table%20Expressions#readme) — the one subquery form the engine accepts, and the documented workaround in section 3
- [Set Operators](../Set%20Operators#readme) — `UNION`/`INTERSECT`/`EXCEPT`, every one of which moves the statement to the database
- [ABAP SQL Joins](../SQL%20Joins#readme) — why a join over buffered tables can be slower than two reads
- [Null Values](../Null%20Values#readme) — the null semantics the engine deliberately reproduces
- [SQL String Functions](../SQL%20String%20Functions#readme) — the per-function engine-support column, in detail
- [Numeric Arithmetic](../Numeric%20Arithmetic#readme) — the ABAP side of the `DIV`/`MOD` sign table
- [Native SQL](../Native%20SQL#readme) — secondary connections, which the engine declines when they are named explicitly
- [Pragmas & Pseudo Comments](../Pragmas%20and%20Pseudo%20Comments#readme) — what a pragma does and does not suppress
- [ABAP Unit Tests](../AUnits#readme) — the test double framework that changes which engine runs your statement
- [Internal Table Keys](../Internal%20Table%20Keys#readme) — standard keys, and why an explicit empty key is better here
- [FOR ALL ENTRIES](../For%20All%20Entries#readme) — the other place where hints between ampersands get recommended

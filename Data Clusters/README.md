# Data Clusters — the ID that is case-sensitive while the names inside it are not, the SQL `DELETE` that destroys the cluster, and the compression default that inverts with the medium

`EXPORT` and `IMPORT` are two of the oldest statements in ABAP and two of the most
widely copy-pasted. Every SAP estate has a report that stuffs a result set into
`INDX` so the next step can pick it up, a "cache" built on `SHARED BUFFER`, and a
BAPI wrapper that moves a complex structure through `DATA BUFFER` because RFC will
not take a nested table.

The thing all of them write is a **data cluster**:

> "A data cluster is a group of data objects grouped together for the purpose of
> storage in a memory medium that can only be accessed using ABAP statements."
> — [ABAP keyword documentation, *ABAP - Data Cluster*](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENDATA_CLUSTER.html)

The last clause is the whole reason this note exists. A data cluster is a **private
binary format sitting in a public relational table**. The table is in the Dictionary,
`SE16` shows it, `SELECT` reads it, your transport can carry it — and none of that
helps, because the only thing that understands the bytes is the kernel's
`EXPORT`/`IMPORT` pair. Every trap below comes from that mismatch between what the
storage *looks* like and what it *is*.

This note is about the **persistent** media — `DATABASE`, `SHARED MEMORY`,
`SHARED BUFFER`, `DATA BUFFER` and `INTERNAL TABLE`. The `MEMORY ID` medium (ABAP
memory, the `SUBMIT`/`CALL TRANSACTION` hand-off) has its own LUW problems and is
covered in [Program Calls & ABAP Memory](../Program%20Calls#readme); the one rule
that carries over from there is repeated in section 4, because it is the single most
expensive one.

What bites, in order of how often it bites:

- the **ID is case-sensitive and silently truncated**, while the **parameter names
  inside the cluster are upper-cased for you** — two identifiers in one statement,
  opposite rules (sections 2 and 3);
- a successful `IMPORT` with `sy-subrc = 0` can leave **every one of your targets
  untouched**, holding whatever they held before (section 4);
- `EXPORT` is a **whole-cluster replace**, not an upsert of the parameters you named
  (section 5);
- a cluster is **bound to the medium it was written to** — you cannot glue `CLUSTD`
  rows together into an `xstring` and import that (section 6);
- a plain SQL `DELETE` or `UPDATE` that hits *some* rows of a multi-row cluster
  leaves a cluster that imports into a short dump, and SAP's own page both recommends
  SQL for admin work and forbids `INSERT` outright (section 7);
- `INDX` — the table everybody uses — is documented as a **template and test object**
  that production code should not use, with the reasons spelled out (section 8);
- compression is **on by default for `DATABASE` and off for everything else**, which
  is the opposite of where you need it (section 9);
- type compatibility is checked **structurally against the stored description**, so
  appending a field to a DDIC structure can short-dump an `IMPORT` of yesterday's
  cluster, and the rescue additions (`ACCEPTING PADDING`, `ACCEPTING TRUNCATION`)
  are mutually exclusive with each other and unavailable on half the media
  (sections 10 and 11);
- `SHARED MEMORY` and `SHARED BUFFER` differ by **one word and by whether your data
  vanishes silently or raises an exception** (section 12);
- and `EXPORT ... TO DATABASE` takes a **database lock until the next commit**,
  which makes it a transaction participant whether you wanted one or not
  (section 13).

Runnable demo: [`ydj_data_cluster_demo.abap`](ydj_data_cluster_demo.abap) — nine
probes. Eight of them need **no DDIC object and touch no database**, because they
run on `DATA BUFFER` and `INTERNAL TABLE`. The ninth, behind a checkbox that
defaults to **off**, writes to `DEMO_INDX_BLOB`, reads it back, lists its directory
and deletes it again.

## 1. The six media, and what each one actually guarantees

| Medium | Lives in | Survives | Needs a DDIC table | Scope |
|---|---|---|---|---|
| `DATA BUFFER xstr` | an `xstring` in your program | nothing — it is a variable | no | whatever you do with the `xstring` |
| `INTERNAL TABLE itab` | an internal table | nothing | no | same |
| `MEMORY ID id` | ABAP memory | the call sequence | no | one external session |
| `DATABASE dbtab(ar) ID id` | rows of an export/import table | a restart | **yes** | the system, committed |
| `SHARED MEMORY dbtab(ar) ID id` | cross-transaction application buffer | nothing | **yes** (for the row type only) | one AS instance |
| `SHARED BUFFER dbtab(ar) ID id` | cross-transaction application buffer | nothing | **yes** (row type only) | one AS instance |

Two things in that table are easy to misread.

**The shared media reference a database table they do not write to.** The doc is
explicit that the table is there to define a row layout, nothing more:

> "When storing data in the shared memory, a reference is made to an export/import
> table, even if the data is not stored in the table itself, but in an appropriately
> structured memory table."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

So `SE16` on that table will show nothing after a `SHARED BUFFER` export, and that is
correct behaviour, not a lost write.

**`DATA BUFFER` is the modern one.** It is the only medium whose output you can put
somewhere *you* control — your own `RAWSTRING` column, an RFC parameter, a queue
payload — and the doc says so, naming the two common uses:

> "A common application of the addition `DATA BUFFER` is to store the new data
> cluster in a field of a DDIC database table with the corresponding data type."

> "Another application is to pass data clusters to an `xstring` typed procedure
> parameter and evaluate them there. This can be used for example in RFC in order to
> pass large amounts of complex data to remote systems."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

`INTERNAL TABLE` exists for one narrow case, and the doc tells you not to reach for
it otherwise:

> "The variant `EXPORT TO DATA BUFFER` is preferred over the variant
> `EXPORT TO INTERNAL TABLE` because it is easier to handle. An export to an internal
> table is beneficial only for very large data clusters and if the available memory is
> almost used up. This is because its memory is requested block by block, while the
> memory for a string must always be available in one piece."

That last sentence is the same allocation argument as
[Table Memory](../Table%20Memory#readme) trap 5 — a 400 MB `xstring` needs 400 MB
*contiguous*, a table of `x(1000)` rows does not.

## 2. Two identifiers in one statement, with opposite case rules

Look at one line:

```abap
EXPORT scarr_tab = itab TO DATABASE demo_indx_blob(sc) ID 'SCARR'.
```

There are two names there. `scarr_tab` is the **parameter name** inside the cluster.
`'SCARR'` is the **ID** of the cluster. They obey different rules, and nothing in the
syntax hints at it.

**Parameter names are folded to uppercase.**

> "The name of a parameter `p1`, `p2`, ... is converted to uppercase letters and can
> have a maximum of 255 characters."
> — [`EXPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_PARAM.html)

So `EXPORT scarr_tab = ...` and `IMPORT SCARR_TAB = ...` match, and the static form
cannot even express anything else.

**The ID is not folded.**

> "`id` expects a flat character-like data object containing an ID no longer than the
> key fields of the export/import table defined between the columns `RELID` and
> `SRTF2`. The ID is case-sensitive."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

`ID 'Scarr'` and `ID 'SCARR'` are two different clusters. The failure mode is the
nice one — `sy-subrc = 4`, nothing found — but only if you check it, and the usual
cause is an ID built at runtime from a field that is not upper-case, e.g. a file name,
a user comment, a material number typed in lower case.

The asymmetry gets worse in the dynamic form, where parameter names are **not**
folded:

> "If specified statically as `b1`, `b2`, ..., the system searches for the names in
> uppercase letters. If specified dynamically in `rtab`, the system searches for the
> names in the case used there."
> — [`IMPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_PARAMETERLIST.html)

Which produces a cluster that is **unreadable by the statement most people write**:

> "In the static case, it is not possible to read any data objects with names
> containing lowercase letters. These names can be defined using the dynamic variant
> of the parameter list for statement `EXPORT`."
> — [`IMPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_PARAMETERLIST.html)

A generic exporter driven by a `ptab` whose first column comes from field names in
mixed case therefore writes a cluster that only another dynamic importer can read.
Probe 1 in the demo writes a cluster both ways and shows the four combinations.

Two more edges of the dynamic form, both **uncatchable**: an empty first column
(`DYN_IMEX_OBJ_NAME_EMPTY`), the same object name twice
(`DYN_IMEX_OBJ_NAME_TWICE`), and a second-column name that does not exist as a data
object (`DYN_IMEX_OBJ_NOT_FOUND`). No `TRY`/`CATCH` helps; a duplicate row in a
generated `ptab` is a short dump.

## 3. The ID is truncated on the right, and two different IDs become one cluster

This is the quietest data-loss bug in the family. The ID is not stored in a field of
its own; it is spread across whatever `CHAR` key fields the table happens to define
between `RELID` and `SRTF2`:

> "This must be followed by at least one key field of type `CHAR` with any name. The
> identifier specified in `id` within the length of the key field is stored here. If
> more than one key field is defined, the identifier is divided among them according
> to the respective length of the key fields. If the total length of the key fields is
> not sufficient for the identifier, it is truncated on the right."
> — [`Export/Import Tables`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENEXPORT_DATA_CLUSTER_INDX.html)

No exception, no `sy-subrc`, no warning. So with an ID key field 22 characters wide
— probe 9 measures the real width on your system — these two are the **same cluster**:

```abap
" both become 'ZREPORT_RESULT_202611_'
EXPORT result = itab1 TO DATABASE indx(zr) ID 'ZREPORT_RESULT_202611_RUN_A'.
EXPORT result = itab2 TO DATABASE indx(zr) ID 'ZREPORT_RESULT_202611_RUN_B'.
```

The second overwrites the first. Every reader gets run B's data under run A's name,
and the code reads correctly at every line. IDs built by concatenating a prefix,
a date and a discriminator put the discriminating part **last**, which is exactly
where the truncation lands. Put the variable part first, or hash it.

The ceiling differs by medium, which is a second thing not to assume:

- **ABAP memory**: *a case-sensitive ID with a maximum of 60 characters*;
- **`DATABASE`**: as long as the key fields, subject to a 900-byte total key limit
  (120 bytes *if the table content is to be transported by specifying a key*);
- **`SHARED MEMORY` / `SHARED BUFFER`**: *the length of the ID in `id` is limited to
  59 or 62 characters depending on whether the addition `CLIENT` is specified or not*.

The demo cannot assert your table's width, so probe 9 measures it with
`DESCRIBE FIELD` and prints it.

## 4. `sy-subrc = 0` means the *cluster* was found, not your data

`IMPORT` has exactly two return codes, and the wording of the successful one is the
whole trap:

> | `sy-subrc` | Meaning |
> |---|---|
> | 0 | "The specified data cluster was found and the content of the parameters in the data cluster was passed to the respective data objects. Nonexistent parameters were ignored." |
> | 4 | "The specified data cluster was not found." |
>
> — [`IMPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_DATA_CLUSTER.html)

*Nonexistent parameters were ignored* — and the target is not cleared either:

> "If a parameter `p1`, `p2`, ... is specified that is not stored in the data cluster,
> the specification is ignored and the data object `dobj` retains its current value."
> — [`IMPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_PARAMETERLIST.html)

So renaming a parameter on the export side, or importing from a cluster written by an
older version of the program, gives you `sy-subrc = 0` and **stale targets**. Inside
a loop that reuses its variables, the previous iteration's data is what you process;
on a first call, you process the initial value and conclude the data was empty.

This is the same mechanism as the `IMPORT` merge in
[Program Calls & ABAP Memory](../Program%20Calls#readme) §3, and it is worth stating
the defensive pattern once:

```abap
CLEAR: gs_header, gt_items.          " the IMPORT will not do this for you
IMPORT header = gs_header
       items  = gt_items
       FROM DATABASE zdj_indx(zr) ID lv_id.
IF sy-subrc <> 0.
  " cluster absent
ELSEIF gs_header IS INITIAL.
  " cluster present, parameter absent or renamed - a DIFFERENT error
ENDIF.
```

The `CLEAR` is not defensive clutter; without it the two branches are
indistinguishable. `IMPORT DIRECTORY` (section 14) is how you tell the difference
properly when the medium is `DATABASE`.

## 5. `EXPORT` replaces the cluster, it does not add to it

A data cluster is written and read as a unit. Exporting one parameter to an ID that
already holds three does not update one of three — it writes a new cluster of one.
The doc states this plainly for the two media where it is most surprising:

> "Any existing data clusters with the same ID `id` are completely overwritten."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html), on `MEMORY ID`

> "When data is exported, any data clusters that have the same client `cl`, row area
> `ar`, and ID `id` are overwritten."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html), on `SHARED MEMORY` / `SHARED BUFFER`

and for the two in-program media it is stated as total replacement of the container:

> "The previous content of `xstr` is overwritten completely."

> "The previous content of `itab` is overwritten completely."

**Not asserted:** the `DATABASE` option's own description does not repeat the
overwrite sentence, so this note does not claim the wording for it. Probe 9 writes
two parameters to a database cluster, re-exports only one to the same ID, and
re-imports both, so you can read the answer off your own system rather than off this
page. The safe assumption meanwhile is the strict one — one `EXPORT` per cluster, all
parameters every time.

The practical consequence: a "status" parameter cannot be bolted onto an existing
cluster by a second `EXPORT`. Two writers that each own one parameter of one ID
will destroy each other's data, with no lock, no error and no trace.

## 6. The cluster belongs to the medium that wrote it

The reasonable-looking idea — read the `CLUSTD` column, concatenate the pieces,
`IMPORT FROM DATA BUFFER` — does not work, and the doc spends a whole hint saying so:

> "For optimization reasons, the binary content of the data cluster can depend on the
> way it is stored. When reconstructed, a data cluster stored in multiple parts is not
> necessarily the same as a data cluster stored as a single cluster. This means that a
> data cluster can usually only be imported using an `IMPORT` statement that matches
> the storage method. Especially, a data cluster stored in a structure for
> export/import tables in multiple rows cannot necessarily be concatenated into a byte
> string that can be imported with `FROM DATA BUFFER`. Even data clusters stored in
> multiple rows can differ between storage methods."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

Two further consequences of the format being private:

- **comparing clusters is meaningless.** Two structures with identical content can
  produce different bytes, because *the undefined content of alignment gaps in
  structures can produce different data clusters with structures that otherwise have
  the same content*. So a cluster is not a checksum, not a cache key, and not
  something to compare with `=`.
- **release matters in one direction.** A cluster from a newer system cannot be read
  by an older one: *An attempt was made to import a dataset originating from an AS
  ABAP of a higher release level. This action is not supported.*
  (`CONNE_ILLEGAL_TRANSPORT_VERS`). That is a system-copy and a downgrade problem,
  and `CL_ABAP_EXPIMP_UTILITIES` exists partly for it — *the release-dependent
  internal format of data clusters can be converted*.

Probe 4 in the demo does the concatenation anyway, inside a `TRY`, and prints which
exception your kernel raises.

## 7. SQL on an export/import table: recommended for admin, forbidden for `INSERT`, fatal in between

Because the storage is an ordinary Dictionary table, SQL works. SAP's page on the
subject is short and worth reading in full, because it both encourages and restricts
the practice in six sentences:

> "It is not a good idea to perform reads or writes on the fields that manage the data
> cluster, such as `CLUSTD` or `SRTF2` and `CLUSTR`. These fields contain the data
> cluster in an internal format and can only be handled correctly using the
> `EXPORT TO DATABASE` and `IMPORT FROM DATABASE` statements."

> "SQL statements should only be used if the corresponding combination of special data
> cluster statements would be too inefficient. The SQL statement `INSERT` should never
> be used on export/import tables."
> — [`SQL Access to Export/Import Tables`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENINDX_TYPE_TABLE_AND_SQL.html)

What *is* endorsed is housekeeping: `SELECT` to search the freely definable columns,
`DELETE` by `RELID` to clear a whole area, and `UPDATE` to rename a cluster — SAP's
own example renames one by setting `relid` and `id` in both `DEMO_INDX_BLOB` and
`DEMO_INDX_TABLE`, with the comment that *solving this problem using the special
cluster statements would be considerably more time-consuming*.

The danger is the multi-row structure (section 14). A cluster can span many rows
numbered by `SRTF2`, and SAP's `DELETE` example is careful to say why it deletes by
area: *Each time, all rows of the data cluster are to be deleted.* A `DELETE` that
removes only some rows — say a cleanup job with `WHERE` on a date column, or a
`SRTF2 > 0` "remove the overflow rows" optimisation — leaves a cluster that is
structurally incomplete, and the next `IMPORT` short-dumps with the most explicit
error message in the whole family:

> `IMPORT_UNEXPECTED_END_OF_DATA` — "The dataset was destroyed. The data is
> distributed among several table entries, and at least one table entry is missing."
> — [`Exceptions in IMPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENRABAX_IMPORT_FROM_DATABASE.html)

It is catchable (`CX_SY_IMPORT_FORMAT_ERROR`), which is cold comfort: the data is
gone, and the dump names the symptom rather than the job that caused it, three weeks
earlier. The partner error for the same cause is `IMPORT_OBJECT_DESTROYED` — *The
data cluster was destroyed.*

Rule of thumb: **`SELECT` and whole-cluster `DELETE` are fine; anything that can
touch a subset of a cluster's rows is not.** For partial-key deletion use the system
class instead, which is built for it — *data clusters can be deleted generically
using partly specified keys*.

## 8. `INDX` is a template, and SAP lists four reasons not to use it

Almost every `EXPORT TO DATABASE` in the wild names `INDX`. The documentation calls
that out directly:

> "A database table `INDX`, delivered by SAP, has the layout for a data cluster in
> multiple rows and can be used as a template for creating custom database tables or
> for test purposes. In production programs, however, it is strongly recommended that
> separate export/import tables are used:
>
> - When data is stored in the table `INDX`, data is at risk of being overwritten or
>   deleted unintentionally by other programs.
> - The custom fields between `SRTF2` and `CLUSTR` do not usually match their own
>   application.
> - The table `INDX` has the delivery class *A* and is client-dependent. The delivery
>   class `L` may be better suited for storing temporary data. If the data needs to be
>   client-independent data, the table used should not contain a client column. This
>   prevents redundant data from being stored.
> - New export/import tables should be created with a BLOB column `CLUSTD`."
> — [`Export/Import Tables`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENEXPORT_DATA_CLUSTER_INDX.html)

The first bullet is the real one, and it is the ID-truncation bug of section 3 with
more blast radius: a shared table plus a narrow ID key field means *another team's*
prefix can collide with yours. There is no locking and no ownership. `RELID` is only
two characters, so the area is not a namespace either — it is 1296 alphanumeric
combinations shared by the whole system.

The fourth bullet matters for new work: a one-row BLOB table is the current
recommendation (*The structure for data clusters in a row is the newer variant and is
recommended for new database tables*), and it makes the entire partial-row problem of
section 7 impossible, because there is only ever one row per cluster.

## 9. Compression is on where it costs you and off where you want it

One addition, two defaults, decided by the medium:

> "This addition determines whether the data in the data cluster is compressed. By
> default, compression is deactivated for all memory media `medium`, except database
> tables. If compression is required, it must be switched on using `ON`. If stored in
> a database table, compression is switched on by default and is only switched off if
> `OFF` is specified."
> — [`EXPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER.html)

So:

- `EXPORT ... TO DATABASE` is already compressed. The `COMPRESSION ON` somebody adds
  "to make it smaller" changes nothing.
- `EXPORT ... TO DATA BUFFER` is **not** compressed — and that is the medium whose
  output you store in your own column or push over RFC. The doc explicitly flags it:
  *compressing the data cluster using the addition `COMPRESSION` should be considered,
  since, by default, compression as a medium is only activated if `DATABASE` is
  specified directly.*
- Reading needs no flag either way: *When a data cluster is imported using `IMPORT`,
  the system automatically recognizes whether or not the data is compressed.*

The cost side is one sentence — *Compression saves space, but it is more
time-consuming* — and the demo's probe 5 prints both sizes for the same table so the
ratio is a number from your data rather than a guess. A decompression fault is
`CX_SY_COMPRESSION_ERROR` / `IMPORT_DECOMPRESS_FAILED`, and the same exception class
guards the hard ceiling:

> "A data cluster can have a maximum of 2 GB. Any attempts to export more than 2 GB
> raise a catchable exception of the class `CX_SY_COMPRESSION_ERROR`. If a different
> resource bottleneck occurs earlier, however, its related exception can be raised
> first."
> — [`EXPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER.html)

That last sentence is why a 2 GB limit is not a 2 GB budget: the realistic failure is
a memory exception well below it, raised somewhere you did not instrument. Note too
that compression is applied *before* the limit is relevant, so the figure is not a
row count you can predict from `lines( )`.

## 10. What `EXPORT` refuses, and what `IMPORT` refuses

**`EXPORT` refuses references.** One clause, and it rules out most object graphs:

> "All data types can be used for the data object `dobj`, except reference types or
> data types that contain reference types as components."
> — [`EXPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_PARAM.html)

That is a syntax-level refusal, and the documented route around it is serialization,
not a trick:

> "To export objects referenced by reference variables, these can first be serialized
> using the statement `CALL TRANSFORMATION` and then exported. In instances of
> classes, the class must implement the interface `IF_SERIALIZABLE_OBJECT`."

So an object goes `CALL TRANSFORMATION id` → `xstring` → `EXPORT`, which is two
formats stacked — see [JSON & XML Serialization](../JSON%20Serialization#readme) for
what the inner one does and does not preserve.

**`IMPORT` refuses type drift.** By default the match is exact:

> "By default, the data objects `dobj` must have the same data type as the parameter
> `p1`, `p2`, ... of the cluster. In internal tables, only the row type and not the
> table category is relevant."
> — [`IMPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_PARAMETERLIST.html)

"Only the row type" is a useful relaxation — a `SORTED TABLE` can import a cluster
written from a `STANDARD TABLE` — with one documented cost: *When importing from
internal tables with non-unique table keys, the order of duplicate rows in relation to
these keys is not retained.* If the export order was load-bearing (see
[Sorting & Deduplication](../Sorting%20and%20Deduplication#readme)), it is not
preserved for you.

Everything else is a mismatch, and the mismatch list is where the real upgrade damage
appears. A structural change gives `CX_SY_IMPORT_MISMATCH_ERROR` with a runtime error
naming exactly what moved: `CONNE_IMPORT_WRONG_COMP_TYPE`,
`CONNE_IMPORT_WRONG_COMP_LENG`, `CONNE_IMPORT_WRONG_COMP_DECS`,
`CONNE_IMPORT_WRONG_FIELD_TYPE`, `CONNE_IMPORT_WRONG_STRUCTURE`,
`IMPORT_ALIGNMENT_MISMATCH`. The default tolerances are narrow:

- type `c` may change length (the conversion rule for source type `c` applies);
- type `n` can be read into type `c` of the same length;
- a **last** component of type `c` may change length, and *alignment gaps in front of
  this component are considered part of the component*;
- a target structure may have **extra components at the top level**, filled with
  initial values — but *a substructure of the target structure must not, however, have
  more components than the corresponding substructure in the source structure*.

And the `INCLUDE` composition is part of the stored type, not just the flat layout:

> "When structures are exported, the information indicating whether the structure
> contains components inherited using the statement `INCLUDE` or inherited from other
> substructures in the ABAP Dictionary is stored. A structure into which data is
> imported must also match the structure in the data cluster with respect to the
> components applied using `INCLUDE`."
> — [`IMPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_PARAMETERLIST.html)

Which is the collision with
[DDIC Structure Extensions](../DDIC%20Structure%20Extensions#readme): an append
structure or a customizing include changes the stored description, so a cluster
written before the extension will not import after it. **Never `EXPORT` a
DDIC-defined structure or table you do not own.** Define a local type for the cluster
and `MOVE-CORRESPONDING` into it; that way an extension to the standard structure
cannot invalidate data already on the database. The extended check even warns about
the generous direction:

> "The rule that a target structure at the highest level may have more components than
> the source structure can cause problems in relation to structures defined in the
> ABAP Dictionary if the structure there is marked as enhanceable. Therefore, this
> situation raises a warning from the extended program check."

## 11. The rescue additions: mutually exclusive, and absent on half the media

When a cluster no longer matches the program, `conversion_options` is the escape
hatch. It has three problems: the additions conflict with each other, they are not
available everywhere, and one of them is documented as defective.

`ACCEPTING PADDING` widens the rules (a longer target for `n`, `p`, `x`; `c` into
`string`; `x` into `xstring`; surplus components in substructures filled with initial
values; and numeric widening `b` → `s`/`i`/`int8`, `s` → `i`/`int8`, `i` → `int8`).
One of those widenings carries a parenthesis that should stop you:

> "Source fields of the type
>
> - `b` can be read into target fields of the types `s`, `i`, and `int8`
> - `s` can be read into target fields of the type `i` and `int8` (but negative
>   numbers are handled incorrectly)
> - `i` can be read into target fields of the type `int8`"
> — [`IMPORT, conversion_options`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_CONVERSION.html)

A documented wrong answer, not an exception: widening `s` (2-byte integer) to `i`
under `ACCEPTING PADDING` corrupts negative values. Positive test data passes. Probe
7 exports `-5` and imports it into type `i` with the addition, and prints what comes
back on your kernel.

There is a wrinkle in even writing that probe, and it is a useful thing to know
about the two integer types nobody uses on purpose:

> "The types `b` and `s` are internal and cannot be specified either statically or
> dynamically in ABAP statements. User-defined data types and data objects in ABAP
> programs have the data types `b` or `s`, provided that they were defined with
> reference to data elements of the ABAP Dictionary that have the DDIC data types
> `INT1` or `INT2`."
> — [`Built-In Numeric Types`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENBUILTIN_TYPES_NUMERIC.html)

So the source field for that widening cannot be declared as `TYPE s` at all — it has
to come in through a DDIC `INT2`, which is how it usually arrives in real code:
from a database column somebody typed narrowly years ago.

`ACCEPTING TRUNCATION` is the mirror image — surplus components **at the highest
level of the source** are cut off, and again a substructure may not differ. And
`IGNORING STRUCTURE BOUNDARIES` flattens `INCLUDE`s and substructures for comparison
purposes, but tightens two other rules in exchange (*a last component of type `c`
cannot have a different length and the target structure cannot have any additional
components*) and is explicitly incompatible:

> "The addition cannot be used together with the additions `ACCEPTING PADDING` and
> `ACCEPTING TRUNCATION`."
> — [`IMPORT, conversion_options`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_CONVERSION.html)

So the two common fixes for "the structure changed" cannot be combined with the fix
for "the structure was reorganised". If a structure both gained a field and had its
includes rearranged, no combination of additions will read the old cluster.

The second half of the list — `IGNORING CONVERSION ERRORS`, `REPLACEMENT CHARACTER`,
`IN CHAR-TO-HEX MODE`, `CODE PAGE INTO`, `ENDIAN INTO` — is available for
`DATA BUFFER`, `INTERNAL TABLE` and `DATABASE` only, and **not** for `MEMORY`,
`SHARED MEMORY` or `SHARED BUFFER` (the `+`/`-` table at the top of the page). This
is the portability trap: moving a working `IMPORT ... FROM DATABASE` to
`FROM SHARED BUFFER` as a caching optimisation can turn a compiling statement into a
non-compiling one, for reasons that have nothing to do with caching.

Two defaults in the code-page group are worth knowing because they decide between
corruption and an exception:

> "The addition `IGNORING CONVERSION ERRORS` also suppresses the exception if the
> number of bytes of an imported character-like component increases during a
> conversion to another code page, and therefore does no longer fit into the target
> object. If the addition is specified, surplus characters are cut off on the right.
> If the addition is not specified, only superfluous blanks are cut off on the right
> without raising an exception."
> — [`IMPORT, conversion_options`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_CONVERSION.html)

Without the addition, trailing blanks are trimmed silently and real overflow raises
`CX_SY_CONVERSION_CODEPAGE`; with it, real characters are trimmed silently and the
replacement character defaults to `#`. Compare
[File Interface](../File%20Interface#readme), where `IGNORING CONVERSION ERRORS` has
the same name and the same effect on a different statement — and
[Byte Strings](../Byte%20Strings#readme) for the conversion classes
`CODE PAGE INTO cp` is meant to feed.

The reason any of this is needed at all is that clusters outlive code pages:

> "Data clusters in databases are not converted when migrating from a non-Unicode
> database to a Unicode system. In a Unicode system, therefore, data clusters may
> sometimes exist that contain non-Unicode characters. These characters are
> automatically converted to Unicode characters in each import."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

Per-import conversion is why a cluster written in 2008 still reads today, and why the
conversion exceptions above are live code paths rather than theory. `IN CHAR-TO-HEX
MODE` is the forensic tool for when it has already gone wrong, and the doc restricts
it to exactly that: *This addition is designed only for temporary programs, enabling
them to import byte strings that were stored incorrectly in fields of the type `c`
and to store them again in a type-compliant way* — adding that such a program *cannot
be transported between systems where character representations require different
numbers of bytes*.

## 12. `SHARED MEMORY` and `SHARED BUFFER` differ by one word and by who loses

They look interchangeable. They are not: they differ in what happens when the buffer
is full, which is the only interesting question a cache ever asks.

> "The two application buffers differ in how the system behaves when reaching the
> memory limit. Both application buffers can be filled to an internal maximum limit,
> which can be adjusted using the profile parameter `rsdb/esm/buffersize_kb`
> (`SHARED MEMORY`) and `rsdb/obj/buffersize` (`SHARED BUFFER`).
>
> - Before the maximum limit of the `SHARED MEMORY` buffer is reached, space must be
>   freed using the statement `DELETE FROM SHARED MEMORY`; otherwise a catchable
>   exception is raised.
> - The buffer of `SHARED BUFFER` is emptied automatically by a displacement when it
>   reaches the maximum limit. This procedure deletes the least used data objects from
>   the buffer."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

So `SHARED MEMORY` is a **managed area you must garbage-collect yourself**, and
`SHARED BUFFER` is an **LRU cache that evicts without telling you**. Picking
`SHARED MEMORY` because the name sounds more permanent gives you a program that works
in test and raises an exception in production once the area fills up; picking
`SHARED BUFFER` gives you an `IMPORT` that returns `sy-subrc = 4` at any moment, for
no reason visible in your code. The second is correct for a cache and fatal for
anything treated as storage.

One more sentence on the `SHARED MEMORY` path deserves its own line, because it loses
data on the way to reporting a problem:

> "If an existing data cluster is to be overwritten by a bigger one when using
> `SHARED MEMORY`, and this would exceed the memory limit, this only deletes the
> existing data cluster."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

A refresh that grows slightly past the limit therefore leaves you with **neither the
new cluster nor the old one**. For a program whose fallback is "re-read from the
database if the buffer is empty" that is survivable; for one that treats the buffer as
the source of truth it is silent data loss.

Both buffers are per application server (*All programs of the same AS instance have
access to these buffers*), so on a multi-instance system each server has its own copy
with its own eviction history — the same consistency problem as
[Table Buffering](../Table%20Buffering#readme). And SAP's recommendation for both is
to use something else entirely:

> "Instead of storing data clusters in the shared memory, it is best to use shared
> objects. Shared objects make it possible to store objects with complex dependencies,
> can be processed like regular objects, and enable multiple users to access the
> shared memory without any copying effort."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

The phrase *without any copying effort* is the operative part: a shared-memory cluster is copied
into your session on every `IMPORT`, so a 50 MB "cache" read by 40 users costs 2 GB
of session memory. [Shared Objects](../Shared%20Objects#readme) covers the
alternative, including why its locking is harder than it looks.

## 13. `EXPORT ... TO DATABASE` is a transaction participant

Three hints, each of which breaks a different assumption.

**It is not committed when the statement ends.** The cluster is *stored under the ID
`id` in the DDIC database table `dbtab` and committed by the next database commit*.
So a cluster exported before a `ROLLBACK WORK` is gone, and one exported in a dialog
step without a commit is invisible to the next step. The whole
[Commit Work Events](../Commit%20Work%20Events#readme) and
[Update Task](../Update%20Task#readme) apparatus applies.

**It takes a lock, and the doc names the consequence.**

> "The statement `EXPORT ... TO DATABASE` sets a database lock until the next database
> commit or rollback. If used incorrectly, this can produce a deadlock."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

This is a **database** lock, not an SAP enqueue — none of the `_SCOPE` reasoning in
[Enqueue Locks](../Enqueue%20Locks#readme) applies, and `SM12` will not show it. Two
background jobs exporting to the same `INDX` area, each holding its lock until a
commit that happens late, is the standard way to produce this. If you export to a
database cluster inside a long LUW, commit promptly or do it last.

**Neither direction is buffered.**

> "The statement `EXPORT ... TO DATABASE` does not support table buffering."

> "The statement `IMPORT ... FROM DATABASE` does not support table buffering."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html) and [`IMPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_MEDIUM.html)

Setting the export/import table to fully buffered in `SE11` does nothing for the
cluster statements. Every `IMPORT FROM DATABASE` is a real database read, which
matters when one sits inside a loop — the technical setting that would normally save
you is not in play. See [Table Buffering](../Table%20Buffering#readme) for the
general bypass list; this is one more entry on it.

## 14. The table: one row or many, and a `FROM wa` range documented two ways

There are two legal layouts for an export/import table, and which one you have
decides whether section 7's partial-row disaster is possible at all.

**One row, BLOB (the current recommendation).** Columns in order:

| # | Column | Type | Note |
|---|---|---|---|
| 1 | `MANDT` | `CLNT` | key; **omit** for client-independent storage |
| 2 | `RELID` | `CHAR(2)` | key; receives the area `ar` |
| 3 | one or more `CHAR` fields, any name | `CHAR` | key; receive the ID, split across them, truncated on the right |
| 4 | any number of free fields | any | written by `FROM wa`, read by `TO wa` |
| 5 | `CLUSTD` | `RAWSTRING`, data element `INDX_CLUST_BLOB` | the cluster |

**Many rows, `LRAW` (the `INDX` layout).** Same key fields, then:

| # | Column | Type | Note |
|---|---|---|---|
| 4 | `SRTF2` | `INT4` | key; row number within the cluster, **filled by the system** |
| 5 | any number of free fields | any | stored **redundantly in every row** |
| 6 | `CLUSTR` | `INT2` | used length of `CLUSTD` in this row |
| 7 | `CLUSTD` | `LRAW`, any length | the cluster, spanning rows |

Three details from that second layout:

- `SRTF2` can overflow. *If more rows are required than allowed by the value range of
  `SRTF2`, an uncatchable exception is raised* — and on old tables the column may be
  `INT1` or `INT2`, where that ceiling is 255 or 32767 rows rather than a theoretical
  number.
- the free fields are duplicated per row (*In each row, the content of the custom
  fields are stored redundantly*), so a "free" timestamp column is not free.
- key length is capped: *the total length of all key fields ... is limited to 900
  bytes*, and *If the table content is to be transported by specifying a key, a limit
  of 120 bytes is required here.* If you intend to ship cluster content in a
  transport, 120 bytes is the real budget.

**The contradiction worth knowing about.** The `EXPORT`/`IMPORT` pages define the
free-field range by naming its delimiters:

> "In an export, the current values of the components of `wa`, which are located
> between the fields `SRTF2` and `CLUSTR`, are written to all rows of the database
> table occupied by the data cluster."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

But the recommended one-row BLOB layout **has no `SRTF2` and no `CLUSTR`**. The
`Export/Import Tables` page describes the same range for that layout positionally
instead — *Any number of fields with freely selectable name and type can follow,
which are filled with values by specifying `FROM wa`* — so the two pages describe one
mechanism with incompatible wording, and the statement page's version does not apply
to the structure the Dictionary page recommends.

This note does not resolve it. If you are building a one-row BLOB table, the
positional rule (everything between the last ID key field and `CLUSTD`) is the one
that can be true; probe 9 fills and reads back a free field on `DEMO_INDX_BLOB` so
you can confirm it on your own system rather than trusting either page.

## 15. Reading the catalogue, and the two words SAP uses for one rule

**`IMPORT DIRECTORY` answers "what is actually in there".** It is the only way to
distinguish "cluster missing" from "parameter missing" without guessing — and it is
available for the `DATABASE` medium only:

> "This statement passes a table of contents of all data objects of a data cluster
> that was written to the database table `dbtab` in the area `ar` and under the ID
> specified in `id` using the statement `EXPORT` to the internal table `itab`."
> — [`IMPORT DIRECTORY`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_DIRECTORY.html)

The target line type must match DDIC structure `CDIR`, whose five columns are more
informative than they look: `NAME` (`CHAR(30)` — note that parameter names may be up
to 255 characters, so a long name is not fully visible here), `OTYPE` (`F` elementary
flat, `G` string, `R` flat structure, `S` deep structure, `T` table with flat line
type, `C` table with deep line type), `FTYPE`, `TFILL` (rows for a table, **bytes**
for a string, 0 otherwise) and `FLENG` (*The value 8 is returned for strings*, i.e.
the reference, not the content). A wrong line type is an uncatchable
`IMPORT_DIR_WRONG_TABLE_STRUC`.

**`CL_ABAP_EXPIMP_UTILITIES` does the four things the statements cannot.** Worth
knowing exists, because each bullet is a problem people solve badly with SQL:

> - "They allow data clusters to be accessed in the individual storage media, of which
>   only parts of the identifier `id` or of the area `ar` are specified, by determining
>   the complete key.
> - Data clusters can be deleted generically using partly specified keys.
> - The release-dependent internal format of data clusters can be converted.
> - Data objects stored using `DATA BUFFER` can be created dynamically when read."
> — [`System Class for Data Clusters`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCL_ABAP_EXPIMP.html)

The last one is `DBUF_IMPORT_CREATE_DATA`, demonstrated by SAP's own program
`DEMO_IMPORT_CREATE_DATA`: it builds the target object from the cluster's own stored
description, which is how you read a cluster whose type you do not have at compile
time. It is also the documented exception to the enumerated-type rule — stored
enumerated objects cannot normally be imported into their base type, and this method
is the one path that can (see [Enumerated Types](../Enumerated%20Types#readme)).

**And the small thing.** The same rule about the `CLIENT` addition is stated with two
different modal verbs on two pages, both reasoning from the same premise:

> "Since each client represents a self-contained unit, the addition `CLIENT` must not
> be used in application programs."
> — [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)

> "Since each client represents a self-contained unit, the addition `CLIENT` should
> not be used in application programs."
> — [`IMPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_MEDIUM.html)

*Must not* on the write side, *should not* on the read side. Treat both as *must
not*: writing a cluster into another client is how you get data that no application
in either client will ever find. Compare
[CDS Client Handling](../CDS%20Client%20Handling#readme) for the declarative version
of the same boundary.

## What the demo shows, and what it refuses to

[`ydj_data_cluster_demo.abap`](ydj_data_cluster_demo.abap) — nine probes, printed
rather than asserted, because several answers are release- and kernel-dependent.

| Probe | Shows | Medium |
|---|---|---|
| 1 | parameter names folded to uppercase; a lowercase name written dynamically and the static `IMPORT` that cannot see it | `DATA BUFFER` |
| 2 | `sy-subrc = 0` with an untouched target — the stale-value trap of section 4 | `DATA BUFFER` |
| 3 | a second `EXPORT` replacing the whole container, not merging into it | `DATA BUFFER` |
| 4 | `INTERNAL TABLE` rows concatenated into an `xstring` and imported — the medium-boundness of section 6 (behind `p_cat`, **off** by default) | both |
| 5 | `COMPRESSION OFF` vs `ON` byte counts on the same table | `DATA BUFFER` |
| 6 | a structural type mismatch and which `CX_SY_IMPORT_MISMATCH_ERROR` text it produces | `DATA BUFFER` |
| 7 | `ACCEPTING PADDING` on a surplus substructure component, and the documented negative-number defect for `s` → `i` | `DATA BUFFER` |
| 8 | the cluster deletion statement for ABAP memory, then `sy-subrc = 4` on the next `IMPORT` | `MEMORY ID` |
| 9 | `DATABASE`: ID case sensitivity, ID key width via `DESCRIBE FIELD`, `FROM wa` free fields, `IMPORT DIRECTORY`, re-export of one parameter — then `DELETE FROM DATABASE` and `COMMIT WORK` | `DATABASE` |

**Probe 9 is behind `p_db`, which defaults to off.** It is the only probe that writes
to the database, needs `DEMO_INDX_BLOB` (SAP's demo content, package `SABAPDEMOS`)
and issues a `COMMIT WORK`. It cleans up after itself with `DELETE FROM DATABASE`
followed by a commit, and it uses its own `RELID` area `DJ` and an ID prefixed
`YDJ_` so it cannot collide with anything SAP ships. Probes 1-8 touch no DDIC object
and no database at all.

What the demo deliberately does not do:

- **no `SHARED MEMORY` / `SHARED BUFFER` probe.** Both write to a cross-transaction
  buffer shared by every program on the AS instance, and `SHARED MEMORY` raises an
  exception when the area is full. A demo report is the wrong thing to be holding
  instance-wide memory, and the eviction behaviour of section 12 cannot be observed
  without filling the buffer, which is not a thing to do on a system other people are
  using.
- **no SQL write to an export/import table.** Section 7 explains why a partial-row
  `DELETE` destroys a cluster; demonstrating it would mean deliberately corrupting
  data, and the resulting short dump is uncatchable in the sense that matters — the
  data does not come back. The runtime error names are quoted instead.
- **no `INDX`.** For the reason SAP gives: *data is at risk of being overwritten or
  deleted unintentionally by other programs*. That cuts both ways.
- **no claim about `DATABASE` overwrite semantics** (section 5). The probe performs
  the experiment and prints the result.

## Quick reference

| You want | Use | Watch for |
|---|---|---|
| hand data to a called program | `EXPORT ... TO MEMORY ID` | the merge semantics — [Program Calls](../Program%20Calls#readme) |
| persist a complex structure | `EXPORT ... TO DATABASE` on **your own** one-row BLOB table | commits, locks, ID truncation |
| put a cluster in your own column, or send it by RFC | `EXPORT ... TO DATA BUFFER` | compression is **off** by default here |
| a per-instance read cache | `SHARED BUFFER` — or better, [Shared Objects](../Shared%20Objects#readme) | evicted silently; `sy-subrc = 4` at any time |
| a managed per-instance area | `SHARED MEMORY` | **you** must free it explicitly; a too-big refresh loses both copies |
| a very large cluster with fragmented memory | `EXPORT ... TO INTERNAL TABLE` | first column `s`/`i`, second `x`; standard table, no secondary keys |
| to know what is in a cluster | `IMPORT DIRECTORY INTO itab` (`DATABASE` only) | line type must be `CDIR` |
| to remove a cluster | the cluster `DELETE` statement for that medium | **never** a partial-row SQL deletion |
| a partial-key or generic delete | `CL_ABAP_EXPIMP_UTILITIES` | not SQL |
| to read a cluster whose type you do not have | `DBUF_IMPORT_CREATE_DATA` | `DATA BUFFER` only |

Five rules that would have prevented most of the incidents behind this note:

1. `CLEAR` your targets before `IMPORT`, then test `sy-subrc` **and** the target.
2. Never export a DDIC structure you do not own — define a local type and
   `MOVE-CORRESPONDING`.
3. Build IDs with the variable part **first**; truncation eats the right-hand end.
4. One `EXPORT` per cluster, all parameters, every time.
5. Your own table, one row, BLOB `CLUSTD`, delivery class `L` for temporary data.

## Sources

Every quotation above was checked verbatim against release 8.16 of the ABAP keyword
documentation:

- [`ABAP - Data Cluster` (section overview)](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENDATA_CLUSTER.html)
- [`EXPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER.html)
- [`EXPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_MEDIUM.html)
- [`EXPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPEXPORT_DATA_CLUSTER_PARAM.html)
- [`IMPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_DATA_CLUSTER.html)
- [`IMPORT, medium`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_MEDIUM.html)
- [`IMPORT, parameter_list`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_PARAMETERLIST.html)
- [`IMPORT, conversion_options`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_CONVERSION.html)
- [`IMPORT DIRECTORY`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPIMPORT_DIRECTORY.html)
- [`DELETE FROM`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPDELETE_CLUSTER.html)
- [`Export/Import Tables`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENEXPORT_DATA_CLUSTER_INDX.html)
- [`SQL Access to Export/Import Tables`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENINDX_TYPE_TABLE_AND_SQL.html)
- [`Exceptions in IMPORT`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENRABAX_IMPORT_FROM_DATABASE.html)
- [`System Class for Data Clusters`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENCL_ABAP_EXPIMP.html)
- [`Built-In Numeric Types`](https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABENBUILTIN_TYPES_NUMERIC.html)

SAP's own runnable demos, worth looking at in `SE38` if you have the demo content:
`DEMO_DATA_CLUSTER` (compression sizes) and `DEMO_IMPORT_CREATE_DATA`
(`DBUF_IMPORT_CREATE_DATA`).

## Related notes in this repository

- [Program Calls & ABAP Memory](../Program%20Calls#readme) — the `MEMORY ID` medium and the `IMPORT` merge
- [Shared Objects](../Shared%20Objects#readme) — what SAP tells you to use instead of shared-memory clusters
- [Table Memory](../Table%20Memory#readme) — why one contiguous `xstring` is harder to allocate than many rows
- [Table Buffering](../Table%20Buffering#readme) — the general bypass list that cluster statements join
- [DDIC Structure Extensions](../DDIC%20Structure%20Extensions#readme) — the append structure that invalidates yesterday's cluster
- [Commit Work Events](../Commit%20Work%20Events#readme) and [Update Task](../Update%20Task#readme) — when "the next database commit" happens
- [Enqueue Locks](../Enqueue%20Locks#readme) — the lock type `EXPORT TO DATABASE` does *not* take
- [Byte Strings](../Byte%20Strings#readme) — `xstring`, code pages and the conversion classes
- [File Interface](../File%20Interface#readme) — `IGNORING CONVERSION ERRORS` on the other statement that has it
- [JSON & XML Serialization](../JSON%20Serialization#readme) — the documented way to get references into a cluster
- [Enumerated Types](../Enumerated%20Types#readme) — stored enumerated objects and the one method that can unwrap them
- [CDS Client Handling](../CDS%20Client%20Handling#readme) — the client boundary `CLIENT cl` crosses
- [Sorting & Deduplication](../Sorting%20and%20Deduplication#readme) — the duplicate-row order an `IMPORT` does not preserve

# Simple Transformations (ST) — the round trip that silently loses a field, the attribute that filters one way and assigns the other, and the extensibility default that swallows your optional element

`CALL TRANSFORMATION id` is covered in
[JSON & XML Serialization](../JSON%20Serialization#readme). This note is about
the *other* thing you can put behind `CALL TRANSFORMATION`: a **Simple
Transformation**, SAP's second programming language, which happens to be XML.

ST is *"an SAP programming language for describing transformations between ABAP
data and XML formats"*. You write it in transaction `STRANS` (or *Edit Object ->
More -> Transformation* in the Object Navigator), and the ST processor *"is
integrated into the ABAP runtime framework"* — it is not an XSLT engine with a
wrapper.

The single idea that produces most of this note:

> *ST programs describe serialization and deserialization simultaneously, that
> is, ABAP data serialized in XML with ST can also be deserialized with the same
> ST program.*

One source text, two directions. That is ST's whole selling point over XSLT, and
it is also the reason nearly every trap below exists: a statement that is obvious
in one direction has a *second* meaning in the other, and the compiler cannot
tell you which one you meant.

The rest of SAP's own comparison against XSLT:

- *ST programs are declarative and thus easier to read.*
- *ST programs only have serial access to the XML data and are therefore very
  efficient even with large data volumes. The nodes in XML data, however, cannot
  be accessed in an arbitrary order.*
- *Objects can be created from ABAP Objects and their methods called in ST
  programs.*
- *ST programs are restricted to the transformation of elementary and structured
  ABAP data, along with internal tables. The transformation of reference
  variables and referenced objects is not currently supported.*

Note what the second bullet costs you: serial access is why ST is fast, and it
is also why there is no *go and find that node* in the language. Everything
below follows from a reader that only moves forwards.

---

## 0. The shape of an ST program

An ST program *"must consist of valid XML data"*. Two namespaces matter: elements
in `http://www.sap.com/transformation-templates` (prefix `tt` *"is used in this
documentation as a convention"*) are **statements**; everything else is a
**literal element**, which means *"they have no semantics within the ST
language"* and is copied to the output or matched against the input.

```xml
<?sap.transformsimple?>
<tt:transform xmlns:tt="http://www.sap.com/transformation-templates">

  <tt:root name="ROOT1"/>              <!-- interface to CALL TRANSFORMATION -->
  <tt:variable name="VARI"/>           <!-- ST-local, not bound to ABAP      -->

  <tt:template>                        <!-- the main template                -->
    <Order>                            <!-- literal element                  -->
      <tt:value ref="ROOT1"/>          <!-- statement                        -->
    </Order>
  </tt:template>

</tt:transform>
```

The first line identifies the transformation type and *"does not need to be
entered because the syntax check adds it automatically"*. `tt:transform` is
mandatory and encloses everything. `tt:root`, `tt:parameter`, `tt:variable`,
`tt:type`, the main template and any subtemplates *"can be in any order"*.

The mental model for execution is worth memorising, because both failure modes
below are failures of it:

- **Serializing:** *"the literal elements of templates are passed to the target
  XML data unchanged and the ST statements specified in between are executed"*.
- **Deserializing:** *"the source XML data is handled as an inbound stream and
  compared to the template element by element"*. Matching elements *"are consumed
  if they are at the same position in the ST program or if there is a statement
  there that can process the element"*.

So deserialization is not a query against a document. It is a **comparison
between two streams**, and anything that desynchronises them is a bug you will
see as missing data, not as a parse error.

---

## 1. Reversibility is something you engineer, not something ST gives you

The language constructs of ST *"support the formulation of reversible
transformations, that is, of programs that provide the original values in the
execution order serialization - deserialization (or vice versa)"*. Then,
immediately:

> *However, it is also possible to write programs that cannot be reversed.*

SAP ships the proof as `DEMO_ST_SYMMETRY`. Reproduced from the doc page:

```xml
<?sap.transformsimple?>
<tt:transform xmlns:tt="http://www.sap.com/transformation-templates">
  <tt:root name="ROOT1"/>
  <tt:root name="ROOT2"/>
  <tt:template>
    <X>
      <tt:value ref="ROOT1"/>
      <tt:value ref="ROOT2"/>
    </X>
  </tt:template>
</tt:transform>
```

Nothing is wrong with it. It has two roots, both are serialized, both are
deserialized, there is no condition and no cleverness. Call it with
`field1 = 'Hello'` and `field2 = ' World!'` and you get one element back,
because *"the `tt.value` statements are not enclosed in separate elements"* and
so the two values *"are grouped in"* `X`:

```xml
<X>Hello World!</X>
```

Now deserialize that same XML with that same program:

> *Accordingly, the result of the deserialization to `result1` is `"Hello
> World!"`, while `result2` retains its initial value, which is different from
> the original content of `field1` and `field2`.*

`result1` got **both** fields concatenated. `result2` got **nothing** — not an
initial value because the XML said so, but because there was nothing left in the
stream by the time the second `tt:value` was reached. And:

- no exception,
- no `sy-subrc`,
- no syntax warning,
- an XML document that is perfectly valid and looks right to a human.

This is the single most important thing to know about ST. The round trip is the
*feature*, so it is easy to assume the round trip is *checked*. It is not. A
non-reversible ST program is a legal ST program.

The documented fix, with its own caveat attached:

> *For a symmetrical transformation, the `tt:value` statements each have to
> appear in separate elements, or they must be separated by a unique text (which
> cannot appear in the first value).*

Read the parenthesis twice. The separator option is **data-dependent**: it works
until some day a value legitimately contains your separator, at which point the
split lands in the wrong place and you are back to silent corruption. Separate
elements are the only fix that cannot be broken by input data.

---

## 2. The rule underneath it: where ST decides an XML value ends

Section 1 is not a quirk of `tt:value`, it falls out of one sentence about
deserialization:

> *The end of the XML value is determined either by the end of the text node (for
> example, at the element end) or by the beginning of a literal text following
> directly in the ST program.*

Those are the **only two** terminators. There is no length prefix, no type-driven
tokenizer, no *read one integer*. So `<X>Hello World!</X>` read into a `string`
can only ever yield the entire text node — which is exactly what happened.

The same sentence also tells you why the separator fix works at all: a literal
text in the template *is* a terminator. An `<X>` element containing
`<tt:value ref="ROOT1"/>`, then a literal `|`, then `<tt:value ref="ROOT2"/>`
round-trips correctly for every value that does not contain `|`.

On the way out, elementary values follow *"the asXML rules for elementary
types"* — the same mapping table that governs `CALL TRANSFORMATION id`, so
everything the [JSON & XML Serialization](../JSON%20Serialization#readme) note
says about `abap_bool` becoming `"X"` and `NUMC` keeping its leading zeros
applies here too, unless you override it with `option`.

---

## 3. `data=` is a condition on the way out and an assignment on the way in

`tt:cond` takes three attributes that gate its content: `using` (a precondition),
`data` (an assertion) and `check` (a condition). In serializations all three are
evaluated, and *"The content of the element `tt:[s-]cond` is serialized only if
all three prerequisites are met."*

`data` is the one to watch, because its two directions are not the same
operation. `DEMO_ST_COND` contains a `tt:d-cond` with `data="ROOT3=333"`, and a
`tt:cond` with `using="type-I(ROOT1), type-I(ROOT2)"` and `data="ROOT1=111"`. The
doc describes serialization of that program as producing its XML fragment
*"regardless of the ABAP data object bound to the data root `ROOT3`"* — and then
describes the reverse direction:

> *The same transformation can deserialize this XML fragment, thereby setting
> `ROOT3` to the value 333.*

So on the way out, `data` is read and filters. On the way in, step 4 of the
deserialization algorithm is:

> *The value asserted in the assertion is assigned to all data nodes specified
> in this assertion.*

`data="ROOT3=333"` **writes 333 into ROOT3**. The same characters are a
comparison in one direction and an assignment in the other, and the one that
assigns is the direction where you are least likely to be looking.

And if the stream disagrees with the assertion:

> *If, during deserialization of the current element of the XML inbound stream, a
> different value is assigned to one of these data nodes, the deserialization is
> terminated with exception `CX_ST_COND_CHECK_FAIL`.*

The doc's own advice on when *not* to use it, which is a useful tell for reading
other people's ST: *"An assertion can be used to assign a value to a data node
without the node being filled by the inbound stream. Instead of an empty element
`tt:[d-]cond`, the statement `tt:assign` should be used in this case."* If you
see `data=` doing assignment work, it should probably have been `tt:assign`.

---

## 4. Whether your condition's content is a *pattern* decides between a silent skip and a dump

This is the sharpest edge in the language, because the deciding factor is a
property of the **content** of your `tt:cond`, not of the attribute you wrote.

From the deserialization algorithm, checking the precondition `using`:

> *If the content of `tt:[d-]cond` is a pattern and the precondition is not met,
> the element `tt:[d-]cond` is skipped and the current element of the inbound XML
> stream is consumed without being deserialized.*

> *If the content of `tt:[d-]cond` is not a pattern and the precondition is not
> met, the deserialization is canceled with the exception `CX_ST_REF_ACCESS`.*

Identical `using` attribute. Identical unmet precondition. One case silently
eats an element and moves on; the other raises. Nothing in the attribute tells
you which branch you are in — you have to know whether what you wrote inside
counts as a pattern.

Step 1 has the same split for matching: a pattern that does not fit is skipped
*and* *"the current element of the XML inbound stream is not consumed"* — note
that it is **not** consumed here, unlike the precondition case above, so the two
skips differ in whether the stream advances.

The useful consequence, stated by the doc as a technique:

> *The element `tt:[d-]cond` without explicit conditions can be used to flag
> optional content in deserializations. This means, if a pattern does not exist
> in the XML inbound stream, its evaluation is skipped without raising an
> exception.*

That is how optional elements are expressed in ST. Which leads directly to the
next section, where that mechanism gets quietly disabled.

---

## 5. `tt:extensible="on"` is the default, and it swallows the element *after* the unexpected one

Start with the baseline: *"In deserializations, XML elements in the input stream
that are not specified in the ST program normally produce an error."* Then the
attribute that relaxes it, with the line that matters:

> *The value `on` states that the current element may have direct subelements
> that are not explicitly specified. This is the standard setting.*

**The standard setting.** Unknown direct subelements are tolerated by default.

That alone is defensible. What is not obvious is the interaction with section 4's
optional-element technique, which SAP documents with its own demo
`DEMO_ST_EXTENSIBLE_1` — a template whose `<a>` is optional (wrapped in
`tt:cond`) and whose `<b>` is mandatory. Feed it `<r><x/><a>1</a><b>2</b></r>`:

> *does not produce the deserialization `A=1` since the unexpected element `x`
> sets the condition for `a` to false. Both `x` and `a` are skipped as
> extension elements and only the mandatory element `b` is deserialized as
> `B=2`.*

One unexpected element at the front cost you **two** elements: itself, and the
perfectly valid `<a>` that followed it. The condition for `a` was evaluated
against `x`, failed, and from there both were extension debris. `A` stays
initial, `B` is fine, no exception is raised, and the XML was never malformed.

The documented fix is `tt:group`, and the doc is honest that it is not free:

> *The problem can be solved by using `tt:group`, although this also resolves
> the order of `a` and `b`*

Fixing it changes your interface contract from *a then b* to *a and b in any
order*. That is a real decision, not a refactor.

Also worth knowing before you reach for the deep variants: `deep-static` *"only
has an effect within the part of the program in which it is set"* while
`deep-dynamic` *"is effective across template calls using `tt:apply` and
`tt:call`"* — so one of them leaks into code you did not write, and they are
otherwise described identically. Both also reach into case distinctions: the
deep settings take effect in `tt:switch` and `tt:group` *"by skipping unexpected
elements that are not covered by a case"*.

---

## 6. `tt:switch` and `tt:group` share a sentence and invert it

Both take a list of `tt:[s-|d-]cond` cases and nothing else (*"Other direct
subelements are not possible"* in each). They look like siblings. The rule about
unconditional cases is where they part:

| | `tt:switch` | `tt:group` |
|---|---|---|
| Serialization-relevant cases with no `using`/`data`/`check` | *"Only one serialization-relevant case may be specified in which no attribute `using`, `data`, or `check` is specified."* | *"Any number of serialization-relevant cases can be specified in which no attribute `using`, `data`, or `check` is specified."* |
| Deserialization-relevant cases with no pattern | *"A maximum of one deserialization-relevant case may be specified that does not contain a pattern."* | *"Only one deserialization-relevant case that does not contain a pattern can be specified."* |
| Cases that run when serializing | *"In successful serializations, exactly one case is executed."* | *"All serialization-relevant cases with fulfilled or no prerequisite `using`, `data`, or `check` are executed in the specified order."* |
| Purpose | pick one alternative | *"react to variable XML input streams containing groups of related elements in free order"* |
| Nothing matches, no standard case | `CX_ST_SWITCH_NO_CASE` | `CX_ST_GROUP_MISSING_CASE` |
| Standard case exists, its own prerequisites fail | `CX_ST_REF_ACCESS` | `CX_ST_REF_ACCESS` |

So `tt:switch` is a `CASE`, and `tt:group` is closer to *a set of things I
expect to see, in any order* — and if you reach for `tt:group` to solve the section 5
ordering problem, note that its serialization semantics are *all matching cases
in sequence*, which is not what a reader coming from `tt:switch` will assume.

The doc's style guidance, which also happens to minimise section 1 risk:
*"serializations and deserializations should be formulated as far as possible in
common cases `tt:cond`, while the directional cases `tt:s-cond` and `tt:d-cond`
should only be used where no common formulation is possible."* Every directional
case is a place where the two directions can drift apart.

---

## 7. Adding `data=` to a group case silently changes how many times it may run

Inside `tt:group`, `frq` controls case frequency: `1` is *"Required case. The case
must be executed exactly once while the group is processed"*, `?` is *"Optional
case. The case is executed only once while the group is processed"*, `*` is
*"Multiple case. The case can be executed any number of times while the group is
processed"*.

The default is the problem. The doc introduces it as *"Implicit frequency: If
the attribute `frq` is not specified explicitly,"* and then splits into two
cases:

> *`frq="1"` is used implicitly in `tt:cond` cases that do not contain data
> conditions (that is, they must be executed in serializations).*

> *`frq="?"` is used implicitly in `tt:cond` cases that contain a data condition
> (that, is they may not be executed in serializations).*

Add a `data` condition to a case for reasons that have nothing to do with
cardinality, and the case flips from **mandatory** to **optional**. An input that
used to fail loudly for a missing element now deserializes happily with that
field left initial.

The group's own vocabulary in the deserialization description is also worth
keeping straight, because it adds a dimension the table above does not have:
frequency `1` is *"Mandatory case. The case is required and searched for"*, `?`
is *"Optional case. The case is not required but searched for"*, and `*` is
*"Fallback case. The case is neither required nor searched for"*. Being neither
required nor searched for is why a `frq="*"` case only picks up the elements the
other cases declined.

---

## 8. `tt:loop`: it initializes your table, it stops positionally, and a node is a table or it is nothing

Three separate facts, all easy to get wrong.

**It initializes the target.** *"In deserializations, the ABAP table is
initialized and the content of element `tt:loop` is also executed in a loop."*
Compare this to the `clear` transformation option described in
[JSON & XML Serialization](../JSON%20Serialization#readme) section 2, where the
default leaves non-table targets holding the previous record's value. Tables
under `tt:loop` do not have that problem. Elementary fields in the same ST
program still do.

**It stops when matching fails, not when the data ends.**

> *The XML data continues to be processed until a position is reached that cannot
> be processed with the content of the element.*

For a single loop over distinctly named elements this is invisible. For nested
loops it is the whole ballgame, and SAP spells out the remedy:

> *If it must be possible to deserialize a transformation, it must be possible to
> properly terminate loop executions, especially in the case of nested `tt:loop`
> loops.*

> *If the XML elements in a loop are not sufficient, the entire loop body can be
> enclosed with a literal XML element, for example, which defines a hierarchy
> level that can be evaluated during deserialization.*

In `DEMO_ST_LOOP` that wrapper is the `<tab2>` element around the inner loop. It
carries no data. It exists so the inner loop knows where to stop — which means
**deleting a seemingly pointless wrapper element from an ST program can break
deserialization while leaving serialization byte-identical.**

**A node is a table everywhere or nowhere.**

> *In a Simple Transformation, a data node can either be handled exclusively as
> an internal table or not at all. This is especially true when splitting a
> template into different transformation directions.*

The second sentence is the warning: `tt:serialize`/`tt:deserialize` make it easy
to write a node as a table in one direction and as something else in the other,
and that is not a supported shape. SAP's `DEMO_ST_SERIALIZE_DESERIALIZE`
deliberately *"serializes a structure and deserializes to an internal table"* —
but that is two different *roots*, not one root used two ways.

---

## 9. `tt:skip` is structural, not a wildcard

`tt:skip` reads like *ignore whatever is here*. It is not — it participates in
the stream comparison:

> *In deserializations, when comparing the template, the `tt:skip` statement is
> compared to the structure of the inbound XML stream as if the skipped elements
> were specified in its place. This means that a `tt:skip` statement with the
> `name` attribute is correct only if this position of the inbound XML stream also
> has the corresponding number of elements of the specified name, and the element
> of a template executed after a `tt:skip` statement must correspond to the
> element in the XML data that follows after the skipped elements.*

So a skip of two `X2` elements against a stream that happens to have one `X2` is
not a tolerant no-op; it is a mismatch. Skipping is a *claim about the document*,
and it has to be true.

The defaults compound this. Without `name` and without `count`,
*"the following XML content of the inbound stream is consumed up to the end of
the current element or non-literal attribute"*. With `name` but no `count`, or
`count="*"`, it takes *"any number of consecutive elements with the name
`name`"*. The `DEMO_ST_GROUP` walkthrough makes the consequence explicit for the
unnamed form:

> *Specifying `count` is necessary because otherwise all subsequent elements
> would be skipped.*

In serializations, `tt:skip` *"is ignored"* — so a skip that is wrong in the
deserialization direction costs you nothing on the way out, and is therefore
invisible to a serialize-only test.

---

## 10. `length` / `minLength` / `maxLength` pad one way and are ignored the other

This is the mechanism behind SAP's note that `DEMO_ST_READ_WRITE` *"is not
symmetrical"* due to `minLength`.

Serialization:

> *The `minLength` or `length` attribute defines the resulting XML value as
> representing at least the number of characters or bytes defined in `len`. If a
> passed value contains fewer characters, or bytes, it is filled on the right with
> blanks or 0x00 until it is of the specified length and an XML value is
> created.*

Deserialization:

> *The `minLength` attribute is ignored by deserialization.*

So `minLength="10"` **pads on the way out and does not trim on the way in**. Send
`'abc'`, get `'abc'` plus seven blanks in the XML, read it back and your string
*"has at least 10 places"*. Round-tripping a `string` through an ST program can
make it longer, permanently, in the database.

Three more details:

- `length` is not a third behaviour: it *"always affects `tt:value` and
  `tt:write` as if `minLength` and `maxLength` were listed at the same time with
  the value specified for `len`"*. So `length` inherits the padding above *and*
  the error below.
- `maxLength` violations raise `CX_ST_CONSTRAINT_ERROR` in **both** directions
  — *"unless only trailing blanks or zero bytes in a serialization of a data
  object with type `c` or `x` are affected"*, with the mirror-image wording for
  deserialization. So trailing blanks in a `c` field get a pass that the
  identical content in a `string` does not.
- Lengths apply to *"the ABAP types `c`, `x`, `string`, and `xstring`"*, and
  *"Any other data types ignore any length specifications"*. Put `maxLength` on a
  packed number and you have written documentation, not a constraint.

---

## 11. The statements that are quietly one-directional

ST has two explicit direction fences: everything inside `tt:serialize` is
*"only respected in serializations"* and everything inside `tt:deserialize` is
*"only respected in deserializations"*. Those are visible in the source.

The ones that do it without announcing themselves:

| Statement | Serialization | Deserialization |
|---|---|---|
| `tt:skip` | *"is ignored"* | consumes elements (section 9) |
| `tt:clear` on a **node** | *"`tt:clear` is ignored in serializations"* | *"the specified nodes or variables (or parameters) are initialized"* |
| `tt:clear` on a **variable** | initialized | initialized |
| `tt:empty` | *"It is ignored (has no content) in serializations."* | expresses an empty pattern |
| `tt:s-cond` / `s-check` | evaluated | *"The content of `tt:s-cond` is never deserialized."* |
| `tt:d-cond` / `d-check` | *"The content of `tt:d-cond` is never serialized."* | evaluated |

`tt:clear` deserves the double row: *"In serializations, only variables (or
parameters) are initialized. If a node is specified with `ref` or if the current
node is specified implicitly, `tt:clear` is ignored in serializations."* The same
statement is live or dead depending on **what kind of thing you point it at** —
and a bare `<tt:clear/>` points at the current node, so the bare form is the dead
one when serializing.

`DEMO_ST_CLEAR` puts `<tt:clear/>` after the value it just read, so on the way in
*"the initial value is assigned to the ABAP data object bound to the data root
`ROOT`"* — the round trip writes the value into the XML and then hands you back
an initial field. Another perfectly legal, perfectly non-reversible program.

One cross-direction sanity rule the doc states outright: *"It makes no sense to
specify `s-check` in `tt:d-cond` or `d-check` in `tt:s-cond`."* It is accepted
syntax; it just cannot ever fire.

---

## 12. Data roots are read-only while serializing

> *the content of a data root cannot be modified by serialization and only writes
> are possible to a data root in deserializations*

Which is the restriction that makes section 11's `tt:clear` asymmetry inevitable
rather than arbitrary, and the reason variables exist at all: a variable is
*"data of the ST program that, unlike the data roots, are not bound to ABAP data
objects"*, so it is the only scratch space available in the serialization
direction.

---

## 13. Scope: subtemplates cannot see the main template's data, and parameters do not come back

Three statements declare named things outside a template — `tt:root`,
`tt:parameter`, `tt:variable` — and they share one namespace: a name *"is not
case-sensitive and must be unique"*, and *"The namespace also includes the data
roots declared with `tt:root` and the variables declared with `tt:variable`"*.
For parameters and variables the doc adds a cap: *"This name can have a maximum
of 30 characters."* (It states this on those two pages, not on the `tt:root`
page.)

All three are main-template-scoped and **not** inherited:

- roots: *"The data roots are not recognized in subtemplates."*
- parameters: *"In subtemplates, the parameters of the main template are not
  known."*
- variables: *"The variables of the main template are not known in
  subtemplates."*

Binding is explicit, via `tt:with-root` and `tt:with-parameter` on `tt:apply`
(subtemplate) or `tt:call` (another ST program). And unbound roots do not fall
back to anything: *"Local data roots to which no node is bound remain undefined,
that is, they do not refer to an ABAP data object"*, with *"At the beginning of a
subtemplate of this type, the current node is undefined."*

Parameter passing is the part that bites, and it is worded identically for
`tt:apply` and `tt:call`:

> *The input parameter `PARA1` is changed in the subtemplate, but the changed
> value is not returned to the actual parameter `VARI1`.*

An input parameter is a copy. Writing to it inside the subtemplate is legal,
does something locally, and is then thrown away. Compare
[Parameter Passing](../Parameter%20Passing#readme) for the ABAP-side version of
the same class of surprise.

---

## 14. Two syntax gotchas you will hit in your first hour

**A second data root cannot be named directly in a condition.** From
`DEMO_ST_CHECK2`: *"It should be noted that the data root `.ROOT2` cannot be
specified directly in the condition and that `ref('.ROOT2')` must be used
instead."* So the condition reads `$ref &lt;= ref('.ROOT2')`, not
`$ref &lt;= .ROOT2`.

**Your comparison operators are XML, so half of them are escaped.** *"In XML, the
character `<` must always be represented by `&lt;`. The character `>`, on the
other hand, can be used directly or represented by `&gt;`."* Hence the
asymmetric-looking but correct pairing of `check="SIZE&lt;10"` with
`check="SIZE>20"` in SAP's own `DEMO_ST_SWITCH2`.

The available conditions are narrow by design: `exist(node)` (*"Met if an ABAP
data object is bound to the node"*), `[not-]initial(...)`, the six comparison
operators, `not(...)`, `and`, `or`, and parentheses — where *"`and` creates a
stronger link than `or`"*. There is no arithmetic and no string handling; if you
need either, that is what `tt:call-method` and ABAP are for.

While you are here, the quoting convention, which explains why ST in the wild
looks inconsistent: SAP's own examples use double quotation marks as the outer
quotes and single quotation marks as the inner ones, but *"as usual in XML, this
is not mandatory"*.

---

## 15. ST will emit invalid XML and not tell you

`tt:attribute` writes a non-literal attribute. The hint attached to its
serialization behaviour:

> *In valid XML data, the attribute names of an XML element must be unique. For
> performance reasons, this is not checked in serializations of non-literal
> attributes. Instead, it must be done by the application developers themselves.*

A deliberate, documented trade: ST can produce a document that no conformant XML
parser will accept, and the ST processor will not stop you. Note that this is a
*specific* hole, not a general one — there is a `CX_ST_INVALID_XML` whose cause
is *"A serialization would produce invalid XML."*, so some invalid output **is**
caught. Duplicate non-literal attribute names are exempted from the check for
speed.

Worth pairing with the [sXML Library](../sXML%20Library#readme) note, which has
the reader-side counterpart: two sXML APIs that disagree about how many
attributes a duplicate-attribute element has.

---

## 16. `tt:lax`: the element name stops mattering, the attributes do not

> *If `tt:lax` is specified with the value `on`, the element in the inbound XML
> stream can have any name, but the expected attributes must still match.*

Half-relaxed matching: the name is a wildcard, the literal attributes are still
enforced exactly — `off` requires *"an identically named element with all literal
attributes `attr` of the same content"*. The deep variants apply the setting to
subelements but *"can be overwritten locally there"*, and *"By default, a template
has the setting `deep-off`"*.

So the defaults for the two robustness knobs point in opposite directions:
`tt:extensible` defaults to **on** (section 5, tolerant of unknown children)
while `tt:lax` defaults to **deep-off** (strict about names). Neither default is
obviously wrong; they are just not the same.

---

## 17. What ST cannot do at all

From the `CALL TRANSFORMATION` transformation-type list, ST does **XML to ABAP**
and **ABAP to XML** only. XSLT additionally does XML to XML and ABAP to ABAP.
Said plainly at the top of the ST documentation:

> *Transformations from ABAP to ABAP and XML to XML are not possible in ST as is
> the case for more general XSLT.*

Plus the two restrictions already quoted in the intro: no arbitrary node access
(serial streams only), and *"The transformation of reference variables and
referenced objects is not currently supported"* — so a structure with a `REF TO`
component is out of scope for ST, which is one of the few places where reaching
for XSLT or the [sXML Library](../sXML%20Library#readme) is the right answer
rather than a failure of nerve.

JSON is *not* on that list of limitations, though: JSON-XML *"can be used to
execute all categories of transformations for JSON that are also possible for
XML"*, so an ST program can drive JSON too.

---

## 18. Exceptions: catch the family, not the leaf

The hierarchy is clean. `CX_TRANSFORMATION_ERROR` is the *"Common superclass of
all transformation-specific exception classes for `CALL TRANSFORMATION`"*, and
*"The direct subclasses are `CX_ST_ERROR` for Simple Transformations and
`CX_XSLT_EXCEPTION` for XSL transformations."*

Four things are worth knowing before you write the `CATCH`:

1. **The subclass list on the `CALL TRANSFORMATION` page is not the whole
   vocabulary.** It names `CX_ST_CONDITION` (*"Error in a transformation
   condition"*), `CX_ST_MATCH` (*"Deserialization match failed"*),
   `CX_ST_REF_ACCESS` (*"Error in data node access"*), `CX_ST_CONSTRAINT_ERROR`,
   `CX_ST_DESERIALIZATION_ERROR` and others — while the feature pages raise
   `CX_ST_COND_CHECK_FAIL`, `CX_ST_MATCH_ELEMENT`, `CX_ST_SWITCH_NO_CASE` and
   `CX_ST_GROUP_MISSING_CASE`, none of which appear in that list. The two sets
   are plainly related, but neither page documents the relationship, so catch
   `CX_ST_ERROR` (or `CX_TRANSFORMATION_ERROR`) and read `PREVIOUS` /
   `get_text( )` rather than betting on a leaf class name.
2. **Some are wrapped.** A too-long value raises `CX_ST_CONSTRAINT_ERROR`
   *"which is wrapped in the exception `CX_ST_DESERIALIZATION_ERROR`"*, and in
   general *"The attribute `PREVIOUS` of the associated exception object always
   contains a reference to the original exception."*
3. **One cannot be caught as itself.** `CX_ST_VALIDATION_ERROR`, raised by a
   failed `xsd-type` validation, carries the note *"This exception cannot be
   caught directly."*
4. **One is outside the family.** `CX_SY_STRING_SIZE_TOO_LARGE` *"does not raise
   an exception of the class `CX_TRANSFORMATION_ERROR` but must be handled
   directly"* — and it is only catchable for some `RESULT` targets. With an
   `IF_IXML_OSTREAM` target, or when kernel methods of the iXML/sXML libraries
   are involved, *"a runtime error always occurs."*

Deserialization errors can also be made resumable: *"The resumability of an
exception of the subclass `CX_ST_DESERIALIZATION_ERROR` can be defined using the
transformation option `exceptions = 'resumable'`."* See
[Exception Flow](../Exception%20Flow#readme) for what `RESUME` actually does.

Finally, for the dynamic call form `CALL TRANSFORMATION (name)` — where `name`
holds *"the uppercase content of a parenthesized character-like data object"* —
*"If a dynamically specified transformation is not found, an exception of the
class `CX_INVALID_TRANSFORMATION` is raised."* The dynamic form is what lets the
demo program compile and run on a system without SAP's demo content. Note that
`CX_INVALID_TRANSFORMATION` is named only on that option's page and does not
appear in the statement's own catchable-exception list, which is why the demo
guards with `CX_ROOT` and prints `get_text( )` instead of catching it by name.

---

## Quick reference

| Thing | Serializing (ABAP -> XML) | Deserializing (XML -> ABAP) |
|---|---|---|
| Two `tt:value` in one element | concatenated into one text node | first one takes everything, second stays initial |
| Value terminator | n/a | end of text node, or next literal text in the template |
| `data="N=v"` | condition: serialize only if `N` = `v` | **assignment**: writes `v` into `N` |
| `using` fails, content is a pattern | n/a | skipped, element consumed |
| `using` fails, content is not a pattern | n/a | `CX_ST_REF_ACCESS` |
| Unknown child element | n/a | tolerated by default (`tt:extensible="on"`) |
| `tt:switch`, unconditional cases | at most one | at most one without a pattern |
| `tt:group`, unconditional cases | any number, all matching run in order | exactly one without a pattern |
| `frq` omitted, case has no `data` | must run | mandatory |
| `frq` omitted, case has `data` | may not run | optional |
| `tt:loop` target table | read | **initialized first** |
| `tt:loop` end | end of table | first position that cannot be matched |
| `tt:skip` | ignored | consumes, and must match structurally |
| `minLength="n"` | right-pads with blanks / `0x00` | ignored |
| `maxLength="n"` | `CX_ST_CONSTRAINT_ERROR` | `CX_ST_CONSTRAINT_ERROR` |
| `length` on `i` / `p` / `d` | ignored | ignored |
| `tt:clear` on a node | ignored | initializes the node |
| `tt:clear` on a variable | initializes | initializes |
| Data root writes | forbidden | allowed |
| Subtemplate sees main roots / params / vars | no | no |
| Writing an input parameter | local only, not returned | local only, not returned |
| Duplicate `tt:attribute` names | not checked, invalid XML emitted | n/a |
| `tt:lax="on"` | n/a | any element name, attributes still enforced |

---

## Demo program

[`ydj_st_demo.abap`](ydj_st_demo.abap) — runnable, read-only, no database
access, no locks, no `COMMIT WORK`.

An ST program is a repository object edited in `STRANS`, so a report cannot
create one. The demo therefore does two things instead:

1. **Round-trips SAP's own demo ST programs** — `DEMO_ST_SYMMETRY`,
   `DEMO_ST_READ_WRITE`, `DEMO_ST_CLEAR` and `DEMO_ST_LOOP` — through
   `CALL TRANSFORMATION (name)` in both directions, printing the intermediate XML
   and comparing input against output. Where the result differs from the input,
   that *is* the trap in sections 1, 10 and 11, observed rather than described.
   The calls are dynamic and guarded, so on a system without SAP demo content
   the report prints "not found" instead of failing to compile.
2. **Demonstrates the section 2 terminator rule in pure ABAP**, with no ST
   program and no demo content required: concatenate two values into one text
   node, show that only the whole node can be recovered, apply the documented
   separator fix, then break that fix by putting the separator inside the first
   value.

---

## Sources

- [Simple Transformations (ST)](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENABAP_ST.html)
- [ST - Structure of ST Programs](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_PROGRAMS_STRUCTURE.html)
- [ST - Overview of Statements](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_STATEMENTS.html)
- [ST - Serialization and Deserialization](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_SERIAL_DESERIAL.html)
- [ST - Symmetry of Serialization and Deserialization](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_SYMMETRY.html)
- [ST - tt:value, Elementary Data Objects](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_VALUE_ELEMENTARY.html)
- [ST - tt:cond, Conditional Transformations](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_COND.html)
- [ST - tt:switch, Case Distinction](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_SWITCH.html)
- [ST - tt:group, Grouping](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_GROUP.html)
- [ST - tt:loop, Internal Tables](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_LOOP.html)
- [ST - tt:skip, Skip Elements](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_SKIP.html)
- [ST - tt:extensible, Extensibility of Literal XML Elements](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_EXTENSIBLE.html)
- [ST - tt:lax, Name Comparisons of Literal XML Elements](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_LAX.html)
- [ST - tt:clear, Initialization](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_CLEAR.html)
- [ST - tt:empty, Empty Content](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_EMPTY.html)
- [ST - tt:serialize, tt:deserialize, Transformation Direction](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_SERIALIZE_DESERIALIZE.html)
- [ST - tt:read-write, Read or Write Variables](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_READ_WRITE.html)
- [ST - length, minLength, maxLength, Specified Length](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_LENGTH.html)
- [ST - check, Conditions](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_CHECK.html)
- [ST - tt:root, Data Roots](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_ROOT.html)
- [ST - tt:parameter, Parameters](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_PARAMETER.html)
- [ST - tt:variable, Variables](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_VARIABLE.html)
- [ST - tt:apply, Call Subtemplate](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_APPLY.html)
- [ST - tt:attribute, Non-Literal Attributes](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_TT_ATTRIBUTE.html)
- [ST - Value Assignments](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABENST_ASSIGNMENTS.html)
- [CALL TRANSFORMATION](https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/ABAPCALL_TRANSFORMATION.html)

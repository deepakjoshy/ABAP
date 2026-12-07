# Bit Expressions & `bit-set( )` — the short operand padded on the *right*, the calculation length your result type does not influence, and the one-byte mask that lands on the wrong byte

ABAP has a bit operator family — `BIT-AND`, `BIT-OR`, `BIT-XOR`, `BIT-NOT` — and one
bit function, `bit-set( )`. They look like the bitwise operators of every other
language, and for operands of equal length they behave like them. The whole difficulty
is in what happens when the operands are **not** the same length, because ABAP's
answer is the opposite of the one C, Java or Python would give.

The cause is a single design decision that is consistent everywhere once you see it:
in ABAP a byte field is a **left-anchored bit set**, not a right-anchored number. Bit
1 is the leftmost bit, so lengthening an operand means appending bits at the *end*,
and a short operand is therefore padded at the back rather than at the front.

> `"MSB for short. Left-most bit in a byte chain."`

> `"LSB for short. Right-most bit in a byte chain."`

This note covers the expression side only. `GET BIT`'s read semantics — 1-based,
MSB-first, past-the-end `sy-subrc = 4`, `BIT_OFFSET_NOT_POSITIVE` on position 0 — are
already in [Byte Strings](../Byte%20Strings#readme) section 6 and are not repeated
here. What follows is `SET BIT`'s write semantics, the operators, the calculation
length, and `bit-set( )`.

## 1. There is no numeric bit operation in ABAP, and the failure is uncatchable

> `"A bit expression formulates a binary calculation."`

> `"The operands must be byte-like, that is, of type x or xstring."`

`i`, `int8`, `p` and `n` are not byte-like. `lv_flags BIT-AND lv_mask` on two integers
is not a bitwise AND on their numeric values — depending on how the operands got there
it is either a syntax error or:

> `"An operand or the result field is not of type x."`
> Runtime error: `BITS_WRONG_TYPE`

That is listed under **uncatchable exceptions**, so no `TRY` protects it — the same
category as the bit-position errors described in
[Byte Strings](../Byte%20Strings#readme) section 6, and for the same reason discussed
in [Checkpoints](../Checkpoints#readme). To do bit arithmetic on a number you must
first convert it to a byte field, and the moment you do that you have moved the number
into a representation where **bit 1 is the most significant bit of the field**, not the
lowest-value bit of the number. Section 2 is why that matters.

This is one instance of a rule the documentation states for the whole family:

> `"There is a strict split between character string processing and byte string processing."`

## 2. The headline: a shorter operand is padded with hexadecimal `0` **on the right**

Every bit expression is first given a length, and that length is taken from the
operands alone:

> `"The calculation length is the length of the longest bit expression operand involved."`

> `"Before the entire expression is evaluated, all operands involved are converted to the length of the longest operand based on the rules for the source field type x and xstring."`

> `"This means that shorter operands are padded with hexadecimal 0 on the right."`

Padded on the **right**. The documentation's own example is the cleanest possible
demonstration, and it is worth reading twice because the literals are hexadecimal even
though they are written in a way that looks binary:

```abap
DATA hex1 TYPE xstring VALUE '10101010'.   " 4 bytes: 10 10 10 10
DATA hex2 TYPE xstring VALUE '0101'.       " 2 bytes: 01 01
```

> `"The result of the following bit expression is hexadecimal 11111010 with a length of 4 bytes."`

So `hex1 BIT-OR hex2` is **`11111010`**, not `10101111`. `hex2` was extended to
`01 01 00 00` and combined with the *first* two bytes of `hex1`. The two bytes you
supplied acted on the two bytes at the **front** of the longer operand, and the two
bytes at the back were OR-ed with zero.

### Why this is a real bug and not a curiosity

Write a mask by hand and it is almost always short:

```abap
DATA lv_field TYPE x LENGTH 4 VALUE 'FFFFFFFF'.
DATA lv_mask  TYPE x LENGTH 1 VALUE '0F'.

DATA(lv_res) = lv_field BIT-AND lv_mask.   " 0F000000  -- not 0000000F
```

`lv_mask` becomes `0F 00 00 00`. The result keeps the lower nibble of **byte 1** and
zeroes bytes 2, 3 and 4.

Now suppose `lv_field` holds a converted integer. The conversion rules for a byte field
read as a number are explicitly **right**-anchored:

> `"Only the last 4 bytes of the source field are converted. If the source field is shorter than 4 bytes, it is extended on the left with the hexadecimal 0 until it is 4 bytes long. The content of these bytes is interpreted as a number stored in big endian order, of type i."`

So the number's low-order bits live in the *last* byte, extension happens **on the
left**, and the bit operators anchor at the opposite end and pad **on the right**. The
two halves of the language disagree by design, because they are modelling two different
things — a number and a set. Masking a converted integer with a short literal therefore
applies the mask to the high-order end, destroys the three low-order bytes, and reports
nothing: there is no `sy-subrc` on a bit expression and no exception on a length
mismatch. Mismatched lengths are the *documented normal case*. See
[Type Conversions](../Type%20Conversions#readme) for the rest of that table.

The two safe habits:

1. **Make the mask the same length as the field,** explicitly and visibly.
2. **Or build it with `bit-set( )`,** which is MSB-anchored in exactly the same way and
   grows its own length to reach the bit you asked for — see section 6.

## 3. The result type is *not* part of the calculation length

This is the sentence that separates bit expressions from arithmetic ones, and the
documentation makes the contrast itself:

> `"Unlike in the calculation type of an arithmetic expression, the type of the result is not included."`

In [Numeric Arithmetic](../Numeric%20Arithmetic#readme) the target field is part of
how the result is computed — that is the whole reason `5 / 2` is `3` into an `i` and
`2.50` into a `p`. Here the opposite holds. Declaring a wide result does **not** widen
the calculation; the narrow calculation happens first and is then fitted to the target:

> `"If used in the statement COMPUTE, the final result of the entire expression is converted to the length of the data object result based on the rules for source field type x and xstring."`

The conversion that then happens is spelled out in the conversion rules for a
byte-like source field and a byte-like target, and it matches the padding rule of
section 2 exactly:

> `"The bytes in the source field are passed left-aligned to the target field. If the target field is longer than the number of bytes passed, it is padded with hexadecimal 0 on the right. If the target field is shorter, it is truncated on the right."`

Two consequences, both silent:

- A **wide target** does not rescue a narrow calculation. Two 1-byte operands into an
  `x LENGTH 4` give a 1-byte result that is then padded on the right — so the answer
  sits in byte 1 and bytes 2 to 4 are `00`.
- A **narrow target truncates on the right**, so it is the **trailing** bytes that are
  lost, not the leading ones. A 4-byte calculation assigned to `x LENGTH 1` keeps
  byte 1 and discards the other three.

### The same expression, three different result types

Nothing about the expression changes; only where you put it does.

> `"In assignments to an inline declaration DATA(var) or FINAL(var) the result of type xstring is in the calculation length."`

> `"If the formal parameter is typed generically, it is set to the type x in the length determined by the operands."`

| Where the expression is used | Type of the result |
|---|---|
| `COMPUTE` / `result = bit_exp` with a declared `result` | the declared type and length of `result` |
| `DATA(var) = bit_exp` / `FINAL(var) = bit_exp` | `xstring`, at the calculation length |
| actual parameter for a **generically typed** formal parameter | `x`, at the calculation length |
| operand of a relational expression | `"the result is used as an operand in the length resulting from the calculation"` |
| argument of a built-in function or constructor expression | same — calculation length |

So a helper method declared `IMPORTING iv_bits TYPE any` receives type `x`, while the
same expression written into an inline declaration one line earlier gives `xstring`.
`DESCRIBE`-style logic or RTTI inside that helper will disagree with what the caller
appears to be holding — see [Runtime Type Services](../Runtime%20Type%20Services#readme).
The underlying statement is on the `bit-set( )` page in the same words:

> `"During assignment to an inline declaration DATA(var) or FINAL(var), the byte chain is handled as a byte string of data type xstring, and when passing a generic typed formal parameter, it is handled as a byte field of data type x."`

## 4. The assignment target is allowed to be `c` or `string` — and that compiles

The assignment page lists what may stand on the left of `result = bit_exp`:

> `"A variable with the type x or xstring."`

> `"A variable with the type c or string."`

> `"An inline declaration DATA(var) or FINAL(var). The data type of the declared variable var is xstring."`

A character target is legal. And because:

> `"a byte chain with the calculation length is calculated and assigned to the left side result like a source field with the type xstring."`

So the character target receives what any byte-to-character assignment produces: **the
hexadecimal digits as text**, two characters per byte, truncated without complaint into
a fixed-length `c`. That is section 2 of
[Byte Strings](../Byte%20Strings#readme), arriving here through a door nobody expects
to find open. It is genuinely useful for logging a bit pattern, and genuinely
destructive if the variable was meant to hold a value.

Note also that `BITS_WRONG_TYPE` is documented as firing when `"An operand or the
result field is not of type x."` — which sits in some tension with a `c`/`string`
target being explicitly permitted on the assignment page. The two pages are not
reconciled in the documentation; treat `x`/`xstring` as the only target you should
rely on, and read a character target as a deliberate rendering step rather than as
part of the calculation.

## 5. Operator priority, and the bracket pair that changes the answer

> `"The order of the columns in the table reflects the priority of the bit operators."`

> `"The operator BIT-NOT has the highest, and BIT-OR the lowest priority."`

The documented order, highest first, is **`BIT-NOT`, `BIT-AND`, `BIT-XOR`, `BIT-OR`**
— derived not from a list but from the column order of the truth table on the operators
page, which is an unusual way to specify a language rule and easy to read past.

> `"Within one level of parentheses, the results of operators with higher priority are formed before the results with operators of a lower priority."`

> `"For adjacent operators of the same priority, the evaluation is performed from left to right, except for the operator BIT-NOT, which is executed from right to left."`

SAP's own example makes the point better than prose can. With
`hex1 = '0011'`, `hex2 = '0101'`, `hex3 = '1100'`:

```abap
hex1 BIT-AND hex2 BIT-OR hex3        " 1101
( hex1 BIT-AND hex2 ) BIT-OR hex3    " 1101
hex1 BIT-AND ( hex2 BIT-OR hex3 )    " 0001
```

The first two agree, which is the trap: adding the brackets you *think* are redundant
confirms your reading, and adding them in the other place produces a completely
different value. `BIT-AND` binds tighter than `BIT-OR`, so the unbracketed form is the
second one.

Brackets do not buy you short-circuiting, though. If the operands are method calls,
every one of them runs before any bit is combined:

> `"If functional methods are specified as operands, they are executed from left to right and from inside to outside before the remainder of the expression is evaluated. The return values are buffered to be used in the corresponding operand positions."`

So there is no bit-expression equivalent of a logical expression's early exit: a
`BIT-AND` whose left operand is all zeroes still calls the method on the right. A
parenthesized sub-expression is likewise only an operand, not a deferred computation:

> `"A bit expression in parentheses can be used as the operand of another bit expression and is not calculated until used in this way."`

## 6. `bit-set( )`: the only bit function, and it sizes itself

> `"Bit functions process individual bits and return byte-like results. Currently, one bit function is available:"`

> `"This built-in function expects an integer numeric value as an argument."`

Three distinct behaviours depending on the sign of the argument:

| `arg` | Result |
|---|---|
| positive | `"the function creates a byte chain in which the bit has the value 1 at the position specified by the argument. All other bits have the value 0."` |
| `0` | `"If the argument has the value 0, the result is an empty byte chain."` |
| negative | `"the function creates a byte chain in which all bits up to and including the place specified by the argument have the value 1 and all bits after this position have the value 0."` |

The negative case is a **prefix fill**, not a bit at a negative index — `bit-set( -4 )`
sets bits 1 to 4. It is the idiomatic way to build a leading mask without a hex
literal, which per section 2 is the thing most likely to be the wrong length.

And it is the right length automatically:

> `"The length of the result is the minimum number of bytes needed to include the set bits."`

> `"The position is counted from left to right starting with the most significant bit (MSB)."`

These two rules together are why `bit-set( )` composes correctly with the padding rule
in both directions. `bit-set( 1 )` is one byte, `80`, which padded on the right inside
a 4-byte expression is `80 00 00 00` — still bit 1. `bit-set( 32 )` needs four bytes to
reach bit 32, so it *is* `00 00 00 01` and needs no padding. Either way the bit lands
where you asked. A hand-written literal has neither property.

Two more documented details:

> `"Unlike the statement SET BIT, the result field does not need to be filled first."`

> `"An empty byte chain defines a generically typed formal parameter as a byte field with a length of 1 and a hexadecimal value of 00."`

So `bit-set( 0 )` is the one case where the result has no length of its own, and the
length it acquires depends on where it is used. Finally, the family has a member hiding
elsewhere in the documentation:

> `"The function boolx is a bit function in principle, but due to its properties is handled as a logical function."`

## 7. `SET BIT`: the `TO` addition, the silent no-op, and a documented contradiction

[Byte Strings](../Byte%20Strings#readme) section 6 covers `GET BIT`. The write side
has its own rules.

> `"This statement sets the bit at bit position bitpos of the byte_string to 1 or, if specified, to the value of data object val."`

> `"The other bits in byte_string remain unchanged."`

`SET BIT n OF field.` sets to 1. `SET BIT n OF field TO lv_val.` sets to whatever
`lv_val` holds — and `lv_val` is checked:

> `"The value of bitpos must be greater than 0 and val must be either 0 or 1, otherwise an uncatchable exception is raised."`

The runtime error for a bad `val` is `BIT_NO_ZERO_OR_ONE`, which is a separate error
from the position one. A `val` computed from anything other than a deliberate 0/1 — an
`sy-subrc`, a `lines( )`, a flag that is `'X'` converted to a number — terminates the
program and cannot be caught.

### Past the end is a silent no-op

> `"If the value of bitpos is greater than the number of bits in byte_string, no replacement is made and sy-subrc is set to 4."`

| `sy-subrc` | Meaning |
|---|---|
| `0` | `"A bit of the data object byte_string was set at position bitpos."` |
| `4` | `"The value of bitpos is greater than the number of bits in byte_string and no bit was set."` |

This is the mirror image of the `GET BIT` behaviour and the more dangerous half. A loop
that sets bits for a growing set of elements against a fixed-length `x LENGTH 4` field
stops recording anything at element 33 and reports it only in a `sy-subrc` nobody
checks, because the statement looks like it cannot fail. The set is then silently
capped at 32 members.

**Switching to `xstring` is not by itself the fix.** `SET BIT` does not extend its
target — the rule above is unconditional, so `SET BIT 1` against an *empty* `xstring`
also does nothing and also returns 4. The documentation states the asymmetry from the
other side, on the `bit-set( )` page:

> `"Unlike the statement SET BIT, the result field does not need to be filled first."`

Which means `SET BIT` *does* need its target long enough beforehand. The two real
options are to size the byte string up front, or to drop `SET BIT` and accumulate with
`bit-set( )` and `BIT-OR`, which sizes the result itself (section 6). An `xstring` does
at least let you choose that size at runtime, and it behaves as you would want through
a reference:

> `"If byte_string has the deep type xstring, a bit is set in the referenced byte string, not in the reference."`

### The target can be a writable expression

> `"byte_string is a result position, that is, either a variable or a writable expression can be specified."`

So `SET BIT sy-index OF hex_tab[ sy-index ].` is legal — a table expression directly
as the write target, which is one of the cleaner demonstrations of writable expressions
anywhere in the documentation.

### A contradiction in the documentation worth knowing about

The two pages do not agree on what the position error is. `GET BIT` lists:

> Cause: `"n is smaller than or equal to 0."`

`SET BIT` lists, for the same runtime error `BIT_OFFSET_NOT_POSITIVE`:

> Cause: `"The bit position is greater than or equal to 0."`

The `SET BIT` entry cannot be right — it would make every valid call an error, and it
contradicts the prose on its own page (`"The value of bitpos must be greater than 0"`).
The `GET BIT` wording and the `SET BIT` prose agree with each other, so that is the
behaviour to program against; the `SET BIT` exception table appears to be a typo. Noted
here because it is the kind of line that makes a reader doubt a correct mental model.

### MSB counting, once more

> `"Counting the bits from the most significant bit (MSB) can have unexpected results when working with components that count from the least significant bit (LSB)."`

The `bit-set( )` page carries the same warning in slightly different words
(`"can be unexpected when working with components that count from the"` LSB). It is
stated three times across the family, which is a reasonable signal of how often it
bites. External interfaces, protocol flag registers and hardware status words are
conventionally LSB-numbered; ABAP is not.

And the purpose statement that ties the two halves together:

> `"Setting single bits is intended in particular for preparing operators in bit expressions."`

> `"The built-in function bit-set can also be used to set an individual bit."`

## 8. What this is actually for: sets as bit masks

The documentation is explicit that bit expressions exist to do set algebra on compact
membership flags — the intersection, union and symmetric difference of sets encoded one
bit per element:

```abap
DATA: p1 TYPE x LENGTH 1 VALUE '5B',   "01011011
      p2 TYPE x LENGTH 1 VALUE '13',   "00010011
      p3 TYPE x LENGTH 1 VALUE 'A5'.   "10100101

FINAL(res) = p1 BIT-AND p2 BIT-AND p3. "00000001
```

> `"The bit operator BIT-AND is then used to determine which attributes are shared by all people. The result shows that only the eighth attribute is shared."`

Read with section 2 in mind, the set framing is the whole explanation for the padding
rule: appending `00` bytes on the right adds **absent members with higher indices**,
which is the only extension that preserves the meaning of every bit already present.
Pad on the left instead and element 1 would become element 9. The behaviour that looks
wrong from a numeric point of view is the only correct one from a set point of view.

Bit expressions may also appear directly inside comparisons — the byte-comparison
operators accept `"single data objects or return values or bit expressions"`, with the
calculation length carrying through (`"If used in relational expressions, the result is
used as an operand in the length resulting from the calculation."`). `BYTE-CO` and
friends, including their shared `sy-fdpos` trap, are in
[Byte Strings](../Byte%20Strings#readme) section 5.

One last operator detail, for generated or assembled expressions:

> `"If BIT-NOT is specified an even number of times, the operand remains unchanged. An odd number negates the operand."`

## Rules of thumb

1. **Never combine byte fields of different lengths without deciding what you mean.**
   The shorter one is padded on the right. If both operands are the same declared
   length this entire note stops applying.
2. **Build masks with `bit-set( )`, not with hex literals.** It is MSB-anchored and
   self-sizing, so it is correct in both the short-mask and long-mask directions.
3. **Do not expect the target type to widen the calculation.** It does not —
   `x LENGTH 4 = <two 1-byte operands>` computes in one byte and pads afterwards.
4. **Treat a converted integer as a number, not a bit set.** Its low-order bits are at
   the right-hand end while ABAP's bit 1 is at the left-hand end, and nothing warns you
   when you mix the two conventions.
5. **Check `sy-subrc` after `SET BIT`.** It silently stops accepting members past the
   last bit of the target and never extends it, whether that target is `x` or
   `xstring`. Size the field first, or accumulate with `bit-set( )` and `BIT-OR`.
6. **Never compute the `val` of `SET BIT ... TO val`.** Anything other than a literal
   `0` or `1` risks `BIT_NO_ZERO_OR_ONE`, which is uncatchable.
7. **Bracket `BIT-AND` against `BIT-OR` explicitly.** The priority is documented only
   as the column order of a truth table, and the reading that feels natural is wrong
   about one of the three forms in section 5.

## Sources

Links are pinned to the versioned 7.58 ABAP keyword documentation host, because the
`abapdocu_latest_index_htm/latest` pages no longer serve their content as markup.

- [`bit_exp` — Bit Expressions](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapcompute_bit.htm) — byte-like operand requirement, `BITS_WRONG_TYPE`, functional-method evaluation order, constructor-expression operands, the set-algebra rationale
- [`bit_exp` — Calculation Length](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenbitexp_length.htm) — the longest-operand rule, right-padding with hexadecimal `0`, the result type exclusion, and the per-position result handling table
- [`bit_exp` — Bit Operators](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenbit_operators.htm) — the truth table, the priority-by-column-order rule, left-to-right vs `BIT-NOT`'s right-to-left
- [`bit_exp` — `( )`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenbit_brackets.htm) — the three-form bracket example in section 5
- [`=`, Bit Expression](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenequals_bit_expr.htm) — the permitted assignment targets, including `c` and `string`
- [`bit_func` — `bit-set`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenbit_functions.htm) — the three argument cases, minimum-byte sizing, the `boolx` note
- [Source Field Type `x`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenconversion_type_x.htm) — the byte-target rule quoted in section 3 (left-aligned, padded right, truncated right) and the contrasting right-anchored big-endian rule for numeric targets quoted in section 2
- [Source Field Type `xstring`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenconversion_type_xstring.htm) — the same table for a variable-length source, including the zero-length cases
- [`SET BIT`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapset_bit.htm) — `TO val`, the `sy-subrc` table, writable expressions, the deep-`xstring` hint, and the contradictory exception cause
- [`GET BIT`](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abapget_bit.htm) — quoted here only for the exception cause that contradicts `SET BIT`; the read semantics belong to [Byte Strings](../Byte%20Strings#readme)
- [`rel_exp` — Comparison Operators for Byte-Like Data Types](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenlogexp_bytes.htm) — bit expressions as comparison operands
- [Statements for Character String and Byte String Processing](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenstring_processing_statements.htm) — the strict character/byte split, and the two statements that are byte-only
- Glossary: [most significant bit](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenmost_significant_bit_glosry.htm) | [least significant bit](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenleast_significant_bit_glosry.htm) | [calculation length](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abencalculation_length_glosry.htm)
- Examples: [`bit_exp` — Bit Operations](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abendata_bit_abexa.htm) | [`bit_func` — Setting Bits](https://help.sap.com/doc/abapdocu_758_index_htm/7.58/en-US/abenbit_func_abexa.htm)

## Related notes in this repository

- [Byte Strings](../Byte%20Strings#readme) — **read this first.** Owns `GET BIT`'s read semantics (section 6), `BYTE-CO` and `sy-fdpos` (section 5), and the byte-to-character hex-digit behaviour that section 4 here depends on
- [Numeric Arithmetic](../Numeric%20Arithmetic#readme) — the *calculation type* of arithmetic expressions, which includes the result type; section 3 here is the deliberate contrast
- [Type Conversions](../Type%20Conversions#readme) — how an integer becomes an `x` field in the first place, and why its low-order bits end up at the opposite end from ABAP's bit 1
- [Runtime Type Services](../Runtime%20Type%20Services#readme) — for the generic formal parameter case in section 3, where the same expression arrives as `x` rather than `xstring`
- [Checkpoints](../Checkpoints#readme) — why an uncatchable exception is not something `TRY` helps with, which applies to `BITS_WRONG_TYPE`, `BIT_NO_ZERO_OR_ONE` and `BIT_OFFSET_NOT_POSITIVE`
- [Character Comparisons](../Character%20Comparisons#readme) — the character-side counterparts of the byte comparison operators

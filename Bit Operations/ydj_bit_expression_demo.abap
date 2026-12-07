*&---------------------------------------------------------------------*
*& Report YDJ_BIT_EXPRESSION_DEMO
*&---------------------------------------------------------------------*
*& Bit expressions - the short operand is padded on the RIGHT.
*&
*& ABAP's bit operators look like every other language's bitwise
*& operators, and for operands of EQUAL length they behave like them.
*& The difference is the mismatched case: ABAP treats a byte field as a
*& LEFT-ANCHORED BIT SET, not a right-anchored number. Bit 1 is the
*& most significant bit, so a shorter operand grows at the END, and a
*& one-byte mask acts on the FIRST byte of a four-byte field.
*&
*&   1. CALC LENGTH    -> longest operand wins and short operands are
*&                        padded with hex 0 ON THE RIGHT. SAP's own
*&                        example: '10101010' BIT-OR '0101' is
*&                        '11111010', NOT '10101111'.
*&   2. RESULT TYPE    -> is NOT part of the calculation length. A wide
*&                        target does not widen the calculation; a
*&                        narrow target truncates afterwards.
*&   3. PRIORITY       -> BIT-NOT > BIT-AND > BIT-XOR > BIT-OR. Two of
*&                        SAP's three bracket forms agree, which is why
*&                        the wrong reading survives review.
*&   4. BIT-NOT        -> an EVEN number of them is a no-op.
*&   5. bit-set( )     -> self-sizing and MSB-anchored, so it composes
*&                        with the padding rule. 0 gives an EMPTY byte
*&                        chain; a NEGATIVE argument is a prefix fill.
*&   6. SET BIT        -> past the end is a SILENT no-op with
*&                        sy-subrc = 4, and the target may be a
*&                        writable expression such as itab[ n ].
*&   7. SET ALGEBRA    -> what the operators are actually for, and the
*&                        reason right-padding is the only correct rule.
*&   8. CHAR TARGET    -> assigning a bit expression to a string is
*&                        legal and yields the HEX DIGITS as text.
*&
*& Read-only. No database access, no repository writes, no locks, no
*& COMMIT. Every value is a local literal.
*&
*& There is nothing catchable here: BITS_WRONG_TYPE,
*& BIT_NO_ZERO_OR_ONE and BIT_OFFSET_NOT_POSITIVE are all UNCATCHABLE
*& exceptions, so the cases that would raise them are commented
*& reference blocks rather than live code. Nothing in this program
*& terminates.
*&
*& GET BIT's read semantics (1-based, MSB-first, sy-subrc = 4 past the
*& end) belong to the Byte Strings note and are not repeated here.
*&
*& Functional calls are hoisted into variables before every WRITE,
*& matching the convention of the sibling demos in this repository.
*&---------------------------------------------------------------------*
REPORT ydj_bit_expression_demo.

CLASS lcl_demo DEFINITION.

  PUBLIC SECTION.

    CLASS-METHODS calculation_length.
    CLASS-METHODS result_type_excluded.
    CLASS-METHODS operator_priority.
    CLASS-METHODS bit_not_parity.
    CLASS-METHODS bit_set_function.
    CLASS-METHODS set_bit_writes.
    CLASS-METHODS set_algebra.
    CLASS-METHODS character_target.

  PRIVATE SECTION.

    " An xstring handed straight to WRITE would be converted by WRITE
    " itself, so the hex text is produced explicitly. x / xstring to
    " string yields the hexadecimal CHARACTERS of each half-byte -
    " which is what we want for display, and is also the subject of
    " probe 8.
    CLASS-METHODS as_hex
      IMPORTING
        iv_bytes       TYPE xsequence
      RETURNING
        VALUE(rv_text) TYPE string.

ENDCLASS.


CLASS lcl_demo IMPLEMENTATION.

  METHOD as_hex.

    " Plain assignment, byte-like to character-like: the result is the
    " hex digits of each byte, two characters per byte.
    rv_text = iv_bytes.

  ENDMETHOD.


  METHOD calculation_length.

    WRITE: / '--- 1. Short operands are padded on the RIGHT ---'.

    " SAP's own example from the Calculation Length page. Note that
    " these literals are HEXADECIMAL even though they read as binary:
    " '10101010' is four bytes of 10, not eight bits.
    DATA lv_hex1 TYPE xstring VALUE '10101010'.   " 4 bytes
    DATA lv_hex2 TYPE xstring VALUE '0101'.       " 2 bytes

    DATA(lv_or)     = lv_hex1 BIT-OR lv_hex2.
    DATA(lv_or_txt) = as_hex( lv_or ).
    DATA(lv_or_len) = xstrlen( lv_or ).

    DATA(lv_h1_txt) = as_hex( lv_hex1 ).
    DATA(lv_h2_txt) = as_hex( lv_hex2 ).

    WRITE: / '  operand 1 (4 bytes) :', lv_h1_txt,
           / '  operand 2 (2 bytes) :', lv_h2_txt,
           / '  BIT-OR              :', lv_or_txt,
           / '  result length       :', lv_or_len.

    " The documented result is 11111010 at a length of 4. If operand 2
    " had been padded on the LEFT the answer would be 10101111. The
    " two bytes supplied acted on the FIRST two bytes of operand 1.
    IF lv_or_txt = '11111010'.
      WRITE: / '  -> padded RIGHT: operand 2 hit bytes 1-2.'.
    ELSE.
      WRITE: / '  -> unexpected; check the release.'.
    ENDIF.

    SKIP.

    " The same rule, in the form it actually reaches production: a
    " hand-written mask is almost always shorter than the field.
    DATA lv_field TYPE x LENGTH 4 VALUE 'FFFFFFFF'.
    DATA lv_mask  TYPE x LENGTH 1 VALUE '0F'.

    DATA(lv_masked)     = lv_field BIT-AND lv_mask.
    DATA(lv_masked_txt) = as_hex( lv_masked ).

    WRITE: / '  field FFFFFFFF BIT-AND mask 0F ->', lv_masked_txt.
    WRITE: / '  the mask became 0F000000, so bytes 2-4 are gone.'.
    WRITE: / '  a numeric reading would have expected 0000000F.'.

  ENDMETHOD.


  METHOD result_type_excluded.

    WRITE: / '--- 2. Result type does not widen the calculation ---'.

    DATA lv_a TYPE x LENGTH 1 VALUE 'F0'.
    DATA lv_b TYPE x LENGTH 1 VALUE '0F'.

    " Both operands are one byte, so the CALCULATION LENGTH is one
    " byte. Declaring a four-byte target does not change that: the
    " one-byte result FF is produced first and then converted to the
    " target length, padding on the right.
    DATA lv_wide TYPE x LENGTH 4.
    lv_wide = lv_a BIT-OR lv_b.

    DATA(lv_wide_txt) = as_hex( lv_wide ).
    WRITE: / '  1-byte calc into x LENGTH 4 :', lv_wide_txt.
    WRITE: / '  -> FF in byte 1, zeroes behind it. Not 000000FF.'.

    SKIP.

    " The other direction. A four-byte calculation assigned to a
    " one-byte field keeps the FIRST byte.
    DATA lv_long1 TYPE xstring VALUE 'AABBCCDD'.
    DATA lv_long2 TYPE xstring VALUE 'FFFFFFFF'.

    DATA lv_narrow TYPE x LENGTH 1.
    lv_narrow = lv_long1 BIT-AND lv_long2.

    DATA(lv_narrow_txt) = as_hex( lv_narrow ).
    WRITE: / '  4-byte calc into x LENGTH 1 :', lv_narrow_txt.
    WRITE: / '  -> AA survives, BBCCDD is dropped. No sy-subrc.'.

    SKIP.

    " Same expression, inline target: the type is xstring and the
    " length is the CALCULATION length, not a declared one.
    DATA(lv_inline)     = lv_long1 BIT-AND lv_long2.
    DATA(lv_inline_txt) = as_hex( lv_inline ).
    DATA(lv_inline_len) = xstrlen( lv_inline ).

    WRITE: / '  same expr into DATA( )      :', lv_inline_txt,
           / '  its length                  :', lv_inline_len.
    WRITE: / '  -> xstring at the calculation length: all 4 bytes.'.

  ENDMETHOD.


  METHOD operator_priority.

    WRITE: / '--- 3. BIT-AND binds tighter than BIT-OR ---'.

    " SAP's bracket example. Documented results: 1101, 1101, 0001.
    DATA lv_h1 TYPE xstring VALUE '0011'.
    DATA lv_h2 TYPE xstring VALUE '0101'.
    DATA lv_h3 TYPE xstring VALUE '1100'.

    DATA(lv_bare)  = lv_h1 BIT-AND lv_h2 BIT-OR lv_h3.
    DATA(lv_left)  = ( lv_h1 BIT-AND lv_h2 ) BIT-OR lv_h3.
    DATA(lv_right) = lv_h1 BIT-AND ( lv_h2 BIT-OR lv_h3 ).

    DATA(lv_bare_txt)  = as_hex( lv_bare ).
    DATA(lv_left_txt)  = as_hex( lv_left ).
    DATA(lv_right_txt) = as_hex( lv_right ).

    WRITE: / '  h1 AND h2 OR h3       :', lv_bare_txt,
           / '  ( h1 AND h2 ) OR h3   :', lv_left_txt,
           / '  h1 AND ( h2 OR h3 )   :', lv_right_txt.

    " The first two agree, so bracketing the way you already read it
    " confirms your reading. Bracketing the other way does not.
    IF lv_bare_txt = lv_left_txt AND lv_bare_txt <> lv_right_txt.
      WRITE: / '  -> unbracketed == AND first. The third form differs.'.
    ELSE.
      WRITE: / '  -> unexpected; check the release.'.
    ENDIF.

  ENDMETHOD.


  METHOD bit_not_parity.

    WRITE: / '--- 4. BIT-NOT: an even count is a no-op ---'.

    DATA lv_src TYPE x LENGTH 1 VALUE '5B'.

    DATA(lv_once)  = BIT-NOT lv_src.
    DATA(lv_twice) = BIT-NOT BIT-NOT lv_src.

    DATA(lv_src_txt)   = as_hex( lv_src ).
    DATA(lv_once_txt)  = as_hex( lv_once ).
    DATA(lv_twice_txt) = as_hex( lv_twice ).

    WRITE: / '  source        :', lv_src_txt,
           / '  BIT-NOT       :', lv_once_txt,
           / '  BIT-NOT twice :', lv_twice_txt.

    IF lv_twice_txt = lv_src_txt.
      WRITE: / '  -> even number of BIT-NOT leaves the operand alone.'.
    ELSE.
      WRITE: / '  -> unexpected; check the release.'.
    ENDIF.

  ENDMETHOD.


  METHOD bit_set_function.

    WRITE: / '--- 5. bit-set( ) sizes itself to reach the bit ---'.

    " Positive argument: one bit set, counted from the MSB, in the
    " minimum number of bytes needed to contain it.
    DATA(lv_b1)  = bit-set( 1 ).
    DATA(lv_b8)  = bit-set( 8 ).
    DATA(lv_b9)  = bit-set( 9 ).
    DATA(lv_b32) = bit-set( 32 ).

    DATA(lv_b1_txt)  = as_hex( lv_b1 ).
    DATA(lv_b8_txt)  = as_hex( lv_b8 ).
    DATA(lv_b9_txt)  = as_hex( lv_b9 ).
    DATA(lv_b32_txt) = as_hex( lv_b32 ).

    DATA(lv_b1_len)  = xstrlen( lv_b1 ).
    DATA(lv_b8_len)  = xstrlen( lv_b8 ).
    DATA(lv_b9_len)  = xstrlen( lv_b9 ).
    DATA(lv_b32_len) = xstrlen( lv_b32 ).

    WRITE: / '  bit-set(  1 ) :', lv_b1_txt,  'len', lv_b1_len,
           / '  bit-set(  8 ) :', lv_b8_txt,  'len', lv_b8_len,
           / '  bit-set(  9 ) :', lv_b9_txt,  'len', lv_b9_len,
           / '  bit-set( 32 ) :', lv_b32_txt, 'len', lv_b32_len.

    SKIP.

    " Zero: an EMPTY byte chain, so xstrlen is 0.
    DATA(lv_b0)     = bit-set( 0 ).
    DATA(lv_b0_len) = xstrlen( lv_b0 ).
    WRITE: / '  bit-set(  0 ) : <empty>    len', lv_b0_len.

    " Negative: a PREFIX FILL, not a bit at a negative index.
    DATA(lv_bneg)     = bit-set( -4 ).
    DATA(lv_bneg_txt) = as_hex( lv_bneg ).
    WRITE: / '  bit-set( -4 ) :', lv_bneg_txt, '(bits 1 to 4)'.

    SKIP.

    " Why this composes correctly. Both operands below are masked
    " against a four-byte field. bit-set( 1 ) is one byte and is
    " padded on the right to 80000000; bit-set( 32 ) is already four
    " bytes. Either way the intended bit survives.
    DATA lv_field TYPE x LENGTH 4 VALUE 'FFFFFFFF'.

    DATA(lv_first)     = lv_field BIT-AND bit-set( 1 ).
    DATA(lv_last)      = lv_field BIT-AND bit-set( 32 ).
    DATA(lv_first_txt) = as_hex( lv_first ).
    DATA(lv_last_txt)  = as_hex( lv_last ).

    WRITE: / '  field BIT-AND bit-set(  1 ) :', lv_first_txt,
           / '  field BIT-AND bit-set( 32 ) :', lv_last_txt.
    WRITE: / '  -> self-sizing is what makes both of these right.'.

  ENDMETHOD.


  METHOD set_bit_writes.

    WRITE: / '--- 6. SET BIT: TO val, silent no-op, itab target ---'.

    " SET BIT without TO sets the bit to 1 and leaves every other bit
    " alone. The field must already exist - unlike bit-set( ), which
    " builds its own result.
    DATA lv_hex TYPE x LENGTH 1.
    SET BIT 1 OF lv_hex.
    SET BIT 8 OF lv_hex.

    DATA(lv_set_txt) = as_hex( lv_hex ).
    WRITE: / '  bits 1 and 8 set :', lv_set_txt, '(expect 81)'.

    " TO 0 clears a single bit.
    SET BIT 1 OF lv_hex TO 0.
    DATA(lv_clr_txt) = as_hex( lv_hex ).
    WRITE: / '  bit 1 cleared    :', lv_clr_txt, '(expect 01)'.

    SKIP.

    " Past the end of the field: NO exception, NO change, sy-subrc 4.
    " This is the half that caps a bit-set silently. The field has 8
    " bits, so position 9 does nothing at all.
    CLEAR lv_hex.
    SET BIT 9 OF lv_hex.
    DATA(lv_subrc) = sy-subrc.
    DATA(lv_past_txt) = as_hex( lv_hex ).

    WRITE: / '  SET BIT 9 OF x LENGTH 1 -> sy-subrc:', lv_subrc,
           / '  field afterwards :', lv_past_txt, '(unchanged)'.

    " SET BIT never EXTENDS its target - switching to xstring does not
    " change that, it only lets you choose the length at runtime. The
    " field must already be long enough. That is the whole point of the
    " bit-set( ) page remark that, unlike SET BIT, ITS result field
    " does not need to be filled first. A four-byte field has 32 bits,
    " so position 9 fits.
    DATA lv_wide TYPE x LENGTH 4.
    SET BIT 9 OF lv_wide.
    DATA(lv_wide_subrc) = sy-subrc.
    DATA(lv_wide_txt)   = as_hex( lv_wide ).

    WRITE: / '  SET BIT 9 OF x LENGTH 4 -> sy-subrc:', lv_wide_subrc,
           / '  field afterwards :', lv_wide_txt, '(expect 00800000)'.

    SKIP.

    " The target is a RESULT POSITION, so a writable expression is
    " allowed - here a table expression, straight after OF.
    TYPES: ty_byte     TYPE x LENGTH 1,
           ty_byte_tab TYPE STANDARD TABLE OF ty_byte WITH EMPTY KEY.

    DATA lt_bytes TYPE ty_byte_tab.
    DO 8 TIMES.
      APPEND INITIAL LINE TO lt_bytes.
    ENDDO.

    DO 8 TIMES.
      SET BIT sy-index OF lt_bytes[ sy-index ].
    ENDDO.

    WRITE: / '  itab[ n ] as the SET BIT target:'.
    LOOP AT lt_bytes INTO DATA(lv_row).
      DATA(lv_idx)     = sy-tabix.
      DATA(lv_row_txt) = as_hex( lv_row ).
      WRITE: / '    row', lv_idx, ':', lv_row_txt.
    ENDLOOP.
    WRITE: / '  -> 80 40 20 10 08 04 02 01, one bit walking right.'.

    " NOT RUN - uncatchable, the program would terminate:
    "   SET BIT 0 OF lv_hex.          "BIT_OFFSET_NOT_POSITIVE
    "   SET BIT 1 OF lv_hex TO 7.     "BIT_NO_ZERO_OR_ONE
    " and, with a non-byte-like operand, BITS_WRONG_TYPE out of a bit
    " expression. No TRY protects any of the three.

  ENDMETHOD.


  METHOD set_algebra.

    WRITE: / '--- 7. What the operators are for: set algebra ---'.

    " SAP's own example. One bit per attribute, one field per group.
    DATA: lv_p1 TYPE x LENGTH 1 VALUE '5B',   "01011011
          lv_p2 TYPE x LENGTH 1 VALUE '13',   "00010011
          lv_p3 TYPE x LENGTH 1 VALUE 'A5'.   "10100101

    DATA(lv_common)  = lv_p1 BIT-AND lv_p2 BIT-AND lv_p3.
    DATA(lv_any)     = lv_p1 BIT-OR  lv_p2 BIT-OR  lv_p3.
    DATA(lv_symdiff) = lv_p1 BIT-XOR lv_p2.

    DATA(lv_common_txt)  = as_hex( lv_common ).
    DATA(lv_any_txt)     = as_hex( lv_any ).
    DATA(lv_symdiff_txt) = as_hex( lv_symdiff ).

    WRITE: / '  intersection  (BIT-AND) :', lv_common_txt,
           / '  union         (BIT-OR ) :', lv_any_txt,
           / '  sym. diff.    (BIT-XOR) :', lv_symdiff_txt.

    " 01 is bit 8. SAP's description: only the eighth attribute is
    " shared by all three groups.
    DATA(lv_bit8) = 0.
    GET BIT 8 OF lv_common INTO lv_bit8.
    WRITE: / '  bit 8 of the intersection:', lv_bit8.

    SKIP.
    WRITE: / '  This is why padding goes RIGHT: appending 00 bytes'.
    WRITE: / '  adds ABSENT members with HIGHER indices, which is the'.
    WRITE: / '  only extension that leaves every existing bit meaning'.
    WRITE: / '  what it meant. Pad left and element 1 becomes 9.'.

  ENDMETHOD.


  METHOD character_target.

    WRITE: / '--- 8. A character target is legal: hex text ---'.

    DATA lv_h1 TYPE xstring VALUE 'AABBCCDD'.
    DATA lv_h2 TYPE xstring VALUE 'FFFFFFFF'.

    " The assignment page permits a target of type c or string. The
    " byte chain is assigned like a source field of type xstring, so a
    " character target receives the HEX DIGITS as text. See section 4
    " of the README for the verbatim wording.
    DATA lv_txt TYPE string.
    lv_txt = lv_h1 BIT-AND lv_h2.

    DATA(lv_txt_len) = strlen( lv_txt ).
    WRITE: / '  into a string      :', lv_txt,
           / '  strlen( )          :', lv_txt_len,
           / '  -> 8 characters for 4 bytes, not 4.'.

    " And a fixed-length c target truncates the TEXT, not the bytes.
    DATA lv_c4 TYPE c LENGTH 4.
    lv_c4 = lv_h1 BIT-AND lv_h2.
    WRITE: / '  into c LENGTH 4    :', lv_c4,
           / '  -> half the hex digits, silently.'.

  ENDMETHOD.

ENDCLASS.


START-OF-SELECTION.

  lcl_demo=>calculation_length( ).
  SKIP.
  lcl_demo=>result_type_excluded( ).
  SKIP.
  lcl_demo=>operator_priority( ).
  SKIP.
  lcl_demo=>bit_not_parity( ).
  SKIP.
  lcl_demo=>bit_set_function( ).
  SKIP.
  lcl_demo=>set_bit_writes( ).
  SKIP.
  lcl_demo=>set_algebra( ).
  SKIP.
  lcl_demo=>character_target( ).

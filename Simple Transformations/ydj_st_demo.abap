*&---------------------------------------------------------------------*
*& Report YDJ_ST_DEMO
*&---------------------------------------------------------------------*
*& Simple Transformations (ST): the round trip that is not checked, and
*& the statements whose meaning changes with the direction of travel.
*&
*& An ST program is a repository object edited in STRANS, so a report
*& cannot create one. This demo therefore OBSERVES SAP's own shipped ST
*& demo programs instead of defining new ones, and proves the one rule
*& that needs no ST program at all in pure ABAP.
*&
*&   1. SYMMETRY   -> DEMO_ST_SYMMETRY has two tt:root and two
*&                    tt:value, both serialized and both deserialized,
*&                    and still loses a field on the round trip because
*&                    the two tt:value sit in ONE element. result1 gets
*&                    both values concatenated, result2 stays initial.
*&                    No exception, no sy-subrc, valid XML.
*&   2. LENGTH     -> DEMO_ST_READ_WRITE carries minLength="10".
*&                    minLength PADS on the way out and is IGNORED on
*&                    the way in, so a 3-character string comes back
*&                    10 characters long.
*&   3. CLEAR      -> DEMO_ST_CLEAR puts <tt:clear/> after the value.
*&                    tt:clear on a node is ignored when serializing
*&                    and initializes when deserializing, so the value
*&                    reaches the XML and an initial field comes back.
*&   4. LOOP       -> DEMO_ST_LOOP is the counter-example: nested
*&                    tt:loop with a literal wrapper element around the
*&                    inner loop, and it round-trips exactly.
*&   5. TERMINATOR -> The rule underneath probe 1, with no ST program
*&                    and no demo content needed: an XML value ends at
*&                    the end of its text node or at the next literal
*&                    text in the template. Those are the only two
*&                    terminators, which is why two adjacent values in
*&                    one node cannot be separated again - and why the
*&                    documented separator fix breaks as soon as the
*&                    separator appears inside the first value.
*&
*& Probes 1-4 call the transformation DYNAMICALLY, so this report
*& compiles and runs on a system without SAP demo content: a missing
*& transformation is reported, not fatal.
*&
*& Read-only. No database access, no locks, no COMMIT WORK, no screens.
*&
*& Docs: base https://help.sap.com/doc/abapdocu_816_index_htm/latest/en-US/
*&       ABENABAP_ST.html               - Simple Transformations (ST)
*&       ABENST_SYMMETRY.html           - symmetry of the two directions
*&       ABENST_TT_VALUE_ELEMENTARY.html - tt:value, where a value ends
*&       ABENST_LENGTH.html             - length / minLength / maxLength
*&       ABENST_TT_CLEAR.html           - tt:clear, initialization
*&       ABENST_TT_LOOP.html            - tt:loop, internal tables
*&       ABAPCALL_TRANSFORMATION.html   - the calling statement
*&---------------------------------------------------------------------*
REPORT ydj_st_demo.

CLASS lcl_st_demo DEFINITION.

  PUBLIC SECTION.

    TYPES:
      " DEMO_ST_LOOP expects a table whose line has an elementary key
      " and a table-like component - the shape from the doc page.
      BEGIN OF ty_line,
        key    TYPE i,
        values TYPE STANDARD TABLE OF i WITH EMPTY KEY,
      END OF ty_line,
      ty_lines TYPE STANDARD TABLE OF ty_line WITH EMPTY KEY.

    CLASS-METHODS:
      symmetry_is_not_checked,
      min_length_pads_one_way,
      clear_is_one_directional,
      nested_loop_round_trips,
      where_a_value_ends.

  PRIVATE SECTION.

    " Separator used by probe 5. A CONSTANTS literal, so the "unique
    " text" of the doc is visible in one place rather than inlined.
    CONSTANTS c_sep TYPE string VALUE '|'.

    " Probes 1-4 never assume SAP demo content exists. The guard is
    " deliberately CX_ROOT: the doc names CX_INVALID_TRANSFORMATION for
    " a dynamically specified transformation that is not found, but it
    " is not in the catchable-exception list on the CALL TRANSFORMATION
    " page, so this demo does not assert that it can be caught by name.
    " get_text( ) tells the reader which it was.
    CLASS-METHODS report_failure
      IMPORTING iv_probe TYPE string
                io_err   TYPE REF TO cx_root.

ENDCLASS.

CLASS lcl_st_demo IMPLEMENTATION.

  METHOD report_failure.

    WRITE: / '   ', iv_probe, 'could not run.'.
    WRITE: / '   Reason:', io_err->get_text( ).
    WRITE: / '   On a system without SAP demo content this is expected;'.
    WRITE: / '   the trap is described in the README regardless.'.

  ENDMETHOD.

  METHOD symmetry_is_not_checked.

    " DEMO_ST_SYMMETRY, reproduced from the doc page:
    "   <tt:root name="ROOT1"/>
    "   <tt:root name="ROOT2"/>
    "   <tt:template>
    "     <X>
    "       <tt:value ref="ROOT1"/>
    "       <tt:value ref="ROOT2"/>
    "     </X>
    "   </tt:template>
    " Two roots in, two roots out, no conditions. Still not reversible.

    DATA(lv_trans) = `DEMO_ST_SYMMETRY`.

    DATA(lv_field1) = `Hello`.
    DATA(lv_field2) = ` World!`.

    DATA lv_xml     TYPE string.
    DATA lv_result1 TYPE string.
    DATA lv_result2 TYPE string.

    WRITE: / '1. THE ROUND TRIP IS THE FEATURE, NOT A GUARANTEE'.
    SKIP.

    TRY.
        " ABAP -> XML
        CALL TRANSFORMATION (lv_trans)
             SOURCE root1 = lv_field1
                    root2 = lv_field2
             RESULT XML lv_xml.

        " and straight back, same program, no changes
        CALL TRANSFORMATION (lv_trans)
             SOURCE XML lv_xml
             RESULT root1 = lv_result1
                    root2 = lv_result2.

        WRITE: / '   field1 in  ->', lv_field1.
        WRITE: / '   field2 in  ->', lv_field2.
        SKIP.
        WRITE: / '   XML        ->', lv_xml.
        SKIP.
        WRITE: / '   result1 out ->', lv_result1.
        WRITE: / '   result2 out ->', lv_result2.
        SKIP.

        IF lv_result1 = lv_field1 AND lv_result2 = lv_field2.
          WRITE: / '   Round trip preserved both fields.'.
        ELSE.
          WRITE: / '   NOT REVERSIBLE. result1 took the whole text node'.
          WRITE: / '   because both tt:value sit inside one element, so'.
          WRITE: / '   nothing was left in the stream for result2.'.
        ENDIF.

        IF lv_result2 IS INITIAL.
          WRITE: / '   result2 is initial - and the XML never said so.'.
        ENDIF.

        WRITE: / '   No exception was raised, and the XML above is'.
        WRITE: / '   valid. There is no return code to inspect'.
        WRITE: / '   either: CALL TRANSFORMATION reports failure by'.
        WRITE: / '   raising CX_TRANSFORMATION_ERROR, not via'.
        WRITE: / '   sy-subrc - so a silent wrong answer leaves'.
        WRITE: / '   nothing behind for a caller to test.'.

      CATCH cx_root INTO DATA(lo_err).
        report_failure( iv_probe = `DEMO_ST_SYMMETRY`
                        io_err   = lo_err ).
    ENDTRY.

    SKIP 2.

  ENDMETHOD.

  METHOD min_length_pads_one_way.

    " DEMO_ST_READ_WRITE, from the doc page, carries
    "   <tt:read-write var="VARI" type="STRING" minLength="10"/>
    " and the page states the transformation is not symmetrical
    " BECAUSE of minLength. This probe shows the direction split:
    "   serializing   -> short values are right-filled to len
    "   deserializing -> minLength is ignored, so nothing trims it back

    DATA(lv_trans) = `DEMO_ST_READ_WRITE`.

    DATA(lv_in) = `abc`.
    DATA lv_xml TYPE string.
    DATA lv_out TYPE string.

    WRITE: / '2. minLength PADS ON THE WAY OUT, IS IGNORED ON THE WAY IN'.
    SKIP.

    TRY.
        CALL TRANSFORMATION (lv_trans)
             SOURCE root = lv_in
             RESULT XML lv_xml.

        CALL TRANSFORMATION (lv_trans)
             SOURCE XML lv_xml
             RESULT root = lv_out.

        WRITE: / '   in          ->', lv_in.
        WRITE: / '   strlen in   ->', strlen( lv_in ).
        SKIP.
        WRITE: / '   XML         ->', lv_xml.
        SKIP.
        WRITE: / '   out         ->', lv_out.
        WRITE: / '   strlen out  ->', strlen( lv_out ).
        SKIP.

        IF strlen( lv_out ) > strlen( lv_in ).
          WRITE: / '   The string came back LONGER than it went in. The'.
          WRITE: / '   padding is real data now - a later comparison'.
          WRITE: / '   against the original value will not match, and'.
          WRITE: / '   nothing on the way in offered to trim it.'.
        ELSEIF lv_out = lv_in.
          WRITE: / '   Same length both ways in this system.'.
        ENDIF.

      CATCH cx_root INTO DATA(lo_err).
        report_failure( iv_probe = `DEMO_ST_READ_WRITE`
                        io_err   = lo_err ).
    ENDTRY.

    SKIP 2.

  ENDMETHOD.

  METHOD clear_is_one_directional.

    " DEMO_ST_CLEAR, reproduced from the doc page:
    "   <tt:root name="ROOT"/>
    "   <tt:template>
    "     <tt:ref name="ROOT">
    "       <X><tt:value/></X>
    "       <tt:clear/>
    "     </tt:ref>
    "   </tt:template>
    " tt:clear pointed at a NODE is ignored while serializing and
    " initializes while deserializing. A bare <tt:clear/> points at the
    " current node, so the bare form is the one that is dead on the way
    " out and live on the way in.

    DATA(lv_trans) = `DEMO_ST_CLEAR`.

    DATA(lv_in) = `payload`.
    DATA lv_xml TYPE string.
    DATA lv_out TYPE string.

    WRITE: / '3. tt:clear ON A NODE: IGNORED OUT, DESTRUCTIVE IN'.
    SKIP.

    TRY.
        CALL TRANSFORMATION (lv_trans)
             SOURCE root = lv_in
             RESULT XML lv_xml.

        CALL TRANSFORMATION (lv_trans)
             SOURCE XML lv_xml
             RESULT root = lv_out.

        WRITE: / '   in   ->', lv_in.
        WRITE: / '   XML  ->', lv_xml.
        WRITE: / '   out  ->', lv_out.
        SKIP.

        IF lv_xml CS lv_in.
          WRITE: / '   The value DID reach the XML: tt:clear was ignored'.
          WRITE: / '   in the serialization direction.'.
        ENDIF.

        IF lv_out IS INITIAL.
          WRITE: / '   The value did NOT survive the way back: the same'.
          WRITE: / '   tt:clear initialized the node after reading it.'.
        ELSE.
          WRITE: / '   Value survived the round trip in this system.'.
        ENDIF.

      CATCH cx_root INTO DATA(lo_err).
        report_failure( iv_probe = `DEMO_ST_CLEAR`
                        io_err   = lo_err ).
    ENDTRY.

    SKIP 2.

  ENDMETHOD.

  METHOD nested_loop_round_trips.

    " DEMO_ST_LOOP is the counter-example: an ST program that IS
    " reversible. The reason is the literal <tab2> element wrapped
    " around the inner tt:loop. It carries no data; it exists so the
    " inner loop has a position it cannot match and therefore knows
    " where to stop. Delete it and serialization is byte-identical
    " while deserialization breaks.

    DATA(lv_trans) = `DEMO_ST_LOOP`.

    DATA lt_itab   TYPE ty_lines.
    DATA lt_result TYPE ty_lines.
    DATA lv_xml    TYPE string.

    " Powers written as repeated multiplication rather than ** so every
    " value stays type i and nothing depends on a float conversion.
    lt_itab = VALUE ty_lines(
                FOR j = 2 UNTIL j > 4
                  ( key    = j
                    values = VALUE #( ( j * j )
                                      ( j * j * j )
                                      ( j * j * j * j ) ) ) ).

    WRITE: / '4. THE COUNTER-EXAMPLE: NESTED tt:loop DONE RIGHT'.
    SKIP.

    TRY.
        CALL TRANSFORMATION (lv_trans)
             SOURCE root = lt_itab
             RESULT XML lv_xml.

        CALL TRANSFORMATION (lv_trans)
             SOURCE XML lv_xml
             RESULT root = lt_result.

        WRITE: / '   lines in    ->', lines( lt_itab ).
        WRITE: / '   lines out   ->', lines( lt_result ).
        SKIP.

        LOOP AT lt_itab INTO DATA(ls_in).
          WRITE: / '   in  key', ls_in-key, 'values', lines( ls_in-values ).
        ENDLOOP.

        LOOP AT lt_result INTO DATA(ls_out).
          WRITE: / '   out key', ls_out-key, 'values', lines( ls_out-values ).
        ENDLOOP.

        SKIP.

        IF lt_result = lt_itab.
          WRITE: / '   Identical. Reversible ST is perfectly possible -'.
          WRITE: / '   it is just not automatic, which is the whole point'.
          WRITE: / '   of probe 1.'.
        ELSE.
          WRITE: / '   Tables differ. Compare the wrapper elements in'.
          WRITE: / '   the transformation against the doc page.'.
        ENDIF.

      CATCH cx_root INTO DATA(lo_err).
        report_failure( iv_probe = `DEMO_ST_LOOP`
                        io_err   = lo_err ).
    ENDTRY.

    SKIP 2.

  ENDMETHOD.

  METHOD where_a_value_ends.

    " The rule underneath probe 1, provable without any ST program:
    " an XML value ends at the end of its text node, or at the next
    " literal text in the template. Those are the only two terminators.
    " So two values written into one text node form a single string
    " that no reader can split again - unless the template puts a
    " literal text between them, which is the documented fix. The fix
    " is data-dependent, and the third part shows it failing.

    DATA lt_parts TYPE STANDARD TABLE OF string WITH EMPTY KEY.

    DATA(lv_a) = `Hello`.
    DATA(lv_b) = ` World!`.

    WRITE: / '5. WHERE AN XML VALUE ENDS (NO ST PROGRAM NEEDED)'.
    SKIP.

    " 5a - no separator: one text node, one recoverable value
    DATA(lv_node) = lv_a && lv_b.

    SPLIT lv_node AT c_sep INTO TABLE lt_parts.

    WRITE: / '   5a. two values, no literal text between them'.
    WRITE: / '       text node   -> <X>' && lv_node && '</X>'.
    WRITE: / '       parts       ->', lines( lt_parts ).
    LOOP AT lt_parts INTO DATA(lv_only).
      WRITE: / '       part', sy-tabix, '->', lv_only.
    ENDLOOP.

    IF lines( lt_parts ) = 1.
      WRITE: / '       ONE part for TWO values. The end of the text node'.
      WRITE: / '       is the only terminator available, so the first'.
      WRITE: / '       read takes everything and the second has nothing'.
      WRITE: / '       left. This is probe 1, with the ST removed.'.
    ENDIF.
    SKIP.

    " 5b - the documented fix: a literal text IS a terminator
    DATA(lv_node_sep) = lv_a && c_sep && lv_b.

    SPLIT lv_node_sep AT c_sep INTO TABLE lt_parts.

    WRITE: / '   5b. same two values, separated by a literal text'.
    WRITE: / '       text node   -> <X>' && lv_node_sep && '</X>'.
    WRITE: / '       parts       ->', lines( lt_parts ).
    LOOP AT lt_parts INTO DATA(lv_part).
      WRITE: / '       part', sy-tabix, '->', lv_part.
    ENDLOOP.

    IF lines( lt_parts ) = 2.
      WRITE: / '       Both values recovered.'.
    ENDIF.
    SKIP.

    " 5c - and the caveat the doc attaches to its own fix: the text
    " must be one "which cannot appear in the first value"
    DATA(lv_a_dirty) = `Hel` && c_sep && `lo`.
    DATA(lv_node_bad) = lv_a_dirty && c_sep && lv_b.

    CLEAR lt_parts.
    SPLIT lv_node_bad AT c_sep INTO TABLE lt_parts.

    WRITE: / '   5c. the separator now occurs inside the first value'.
    WRITE: / '       first value -> ', lv_a_dirty.
    WRITE: / '       text node   -> <X>' && lv_node_bad && '</X>'.
    WRITE: / '       parts       ->', lines( lt_parts ).
    LOOP AT lt_parts INTO DATA(lv_bad_part).
      WRITE: / '       part', sy-tabix, '->', lv_bad_part.
    ENDLOOP.

    IF lines( lt_parts ) > 2.
      WRITE: / '       The split landed in the wrong place. The fix held'.
      WRITE: / '       until a value legitimately contained the'.
      WRITE: / '       separator. Separate ELEMENTS cannot be broken'.
      WRITE: / '       this way - which is why the doc lists them first.'.
    ENDIF.

    SKIP 2.

  ENDMETHOD.

ENDCLASS.

START-OF-SELECTION.

  lcl_st_demo=>symmetry_is_not_checked( ).
  lcl_st_demo=>min_length_pads_one_way( ).
  lcl_st_demo=>clear_is_one_directional( ).
  lcl_st_demo=>nested_loop_round_trips( ).
  lcl_st_demo=>where_a_value_ends( ).

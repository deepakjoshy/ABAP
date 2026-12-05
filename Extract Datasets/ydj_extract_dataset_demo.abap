*&---------------------------------------------------------------------*
*& Report YDJ_EXTRACT_DATASET_DEMO
*&---------------------------------------------------------------------*
*& Extract datasets - FIELD-GROUPS / INSERT / EXTRACT / SORT / LOOP /
*& AT, and the three places where the group key is not the key you
*& wrote.
*&
*& WHAT THIS PROGRAM IS NOT
*&
*&   It is not a recommendation. SAP's own wording on every page of
*&   this family is "Extracts are obsolete. Internal tables should be
*&   used instead." This file exists because the statements are still
*&   compiled, still appear in classic reports, and fail in ways that
*&   look like your own bug.
*&
*& WHY THERE IS NO PROBE 2, 3, 4 ... AS SEPARATE BLOCKS
*&
*&   Three documented rules make a multi-scenario demo impossible, and
*&   that impossibility is itself the first thing to learn:
*&
*&     "There is only one extract dataset for each ABAP program."
*&     "The content of the extract dataset cannot be deleted
*&      explicitly."
*&     "A LOOP loop simultaneously ends the construction of the
*&      extract dataset."
*&
*&   One dataset, no way to empty it, and the first SORT or LOOP seals
*&   it for the rest of the internal session. So this report builds ONE
*&   dataset, sorts it ONCE, loops it ONCE, and every observation below
*&   is made inside that single pass.
*&
*& WHAT IS OBSERVED, IN PASS ORDER
*&
*&   A. The field group that was never given a field.
*&      FG_BARE gets no INSERT at all, yet its rows still carry
*&      GV_SEQ and GV_AIRLINE, because a field group "to which no
*&      fields are explicitly added still contains the field of the
*&      special field group" header.
*&
*&   B. THE STAR: the minimum integer silently becomes 0.
*&      GV_SEQ is set to -2147483648 and printed during the build.
*&      It comes back out of the dataset as 0, because fields of type
*&      s / i / int8 "with the minimum value -32768, -2147483648, or
*&      -9223372036854775808 are set to the value 0 when extracted to
*&      the field group" header. No exception, no sy-subrc, no dump.
*&
*&   C. INSERT registers a pointer, EXTRACT reads it.
*&      All INSERT statements run BEFORE any variable is assigned, so
*&      every field group is built from initial values - and the rows
*&      still come out full, because "The components of a field group
*&      are pointers to data objects whose content is appended to the
*&      extract dataset as a line".
*&
*&   D. The group key comes from INSERT order, not from SORT BY order.
*&      header is built as GV_SEQ then GV_AIRLINE. The sort is
*&      BY GV_AIRLINE GV_SEQ - deliberately the other way round. The
*&      doc defines AT NEW by "the beginning or end of a group of lines
*&      with the same content in the component" fieldi and "in the
*&      component left of" fieldi, and left-of is measured in header.
*&      So, in the printed output:
*&        AT NEW GV_AIRLINE  fires TWICE inside LH (key = seq+airline)
*&        AT NEW GV_SEQ      does NOT fire at the LH -> UA boundary
*&                           (key = seq alone, and seq stays 2 there)
*&      Neither block means what its name suggests.
*&
*&   E. Fields of other field groups are stale, not cleared.
*&      LOOP "assigns the content of the components from the current
*&      line of the extract dataset to the data objects that make up
*&      the field group of the line" - and says nothing about the
*&      rest. On an FG_LEG line, GV_CITY is whatever the previous
*&      FG_ROUTE line left there. Harmless for the nested-report case
*&      it was designed for; wrong on the FG_BARE line at the end.
*&
*&   F. AT fg1 WITH fg2 needs STABLE, and the default is unstable.
*&      WITH is a test on the PHYSICAL next line, while "Sorting is
*&      unstable by default". A route row and its own leg rows tie on
*&      every header field here, so without STABLE their relative
*&      order is undefined and the WITH block becomes a coin flip.
*&      SORT ... STABLE is used below for exactly that reason.
*&
*&   G. sum( ) and cnt( ) in the two blocks that fill them.
*&      Both "can be accessed only within a" LOOP and are filled by
*&      AT END OF / AT LAST. cnt(GV_AIRLINE) inside the GV_SEQ group
*&      counts 2 for seq 2, because that group spans two airlines -
*&      the same key-order fact as D, seen from the aggregate side.
*&
*&   H. sy-subrc after ENDLOOP: 0 = "The loop was run at least once."
*&
*& NOT EXECUTED HERE, ON PURPOSE
*&
*&   Every failure in this family is an UNCATCHABLE exception - there
*&   is no TRY/CATCH to wrap it in, so a demo cannot show it and stay
*&   runnable. The four interesting ones are written as commented
*&   blocks at the end of the class, with the runtime error names:
*&   EXTRACT_INSERT_LOCAL_DATA, INSERT_INTO_LOCKED_FIELD_GROUP,
*&   EXTRACT_AFTER_SORT/LOOP and LOOP_WITHIN_LOOP.
*&
*& SCOPE
*&
*&   Zero database access, zero locks, zero COMMIT WORK, zero screens.
*&   Every row is built from literals. FIELD-GROUPS must sit in the
*&   global declaration part, so the declarations are global and the
*&   logic lives in a local class method - the same shape SAP uses in
*&   its own extract examples, and permitted because "In methods of
*&   local classes of programs other than class pools, the statement
*&   INSERT is possible for globally defined field groups."
*&---------------------------------------------------------------------*
REPORT ydj_extract_dataset_demo.

* Global, flat, and NOT local to any procedure. INSERT accepts only
* "A list of global flat data objects"; a local one is the runtime
* error EXTRACT_INSERT_LOCAL_DATA.
DATA: gv_seq     TYPE i,
      gv_airline TYPE c LENGTH 3,
      gv_city    TYPE c LENGTH 12,
      gv_note    TYPE c LENGTH 24.

* header is not just another name. Declaring it makes its components
* "the initial part of all remaining field groups of the program" and
* the standard sort key. fg_bare below is never given a field of its
* own and is still not empty.
FIELD-GROUPS: header, fg_route, fg_leg, fg_bare.

CLASS lcl_demo DEFINITION.
  PUBLIC SECTION.
    CLASS-METHODS:
      build_field_groups,
      fill_dataset,
      sort_dataset,
      read_dataset.
  PRIVATE SECTION.
    CLASS-METHODS:
      add_route IMPORTING iv_airline TYPE c
                          iv_seq     TYPE i
                          iv_city    TYPE c,
      add_leg   IMPORTING iv_airline TYPE c
                          iv_seq     TYPE i
                          iv_note    TYPE c,
      stamp     IMPORTING iv_tag     TYPE c.
ENDCLASS.

CLASS lcl_demo IMPLEMENTATION.

*---------------------------------------------------------------------*
* Observation C: every INSERT below runs while all four variables are
* still initial. INSERT records WHICH data objects a row type consists
* of, not what they currently hold.
*---------------------------------------------------------------------*
  METHOD build_field_groups.

    WRITE: / '=== build: INSERT runs on initial variables ==='.
    WRITE: / '  gv_airline at INSERT time:', gv_airline.
    WRITE: / '  gv_seq     at INSERT time:', gv_seq.

*   Deliberately seq FIRST, airline SECOND. The sort later is the
*   other way round, and AT NEW follows THIS order, not the sort.
    INSERT gv_seq gv_airline INTO header.

    INSERT gv_city INTO fg_route.
    INSERT gv_note INTO fg_leg.

*   fg_bare gets nothing. Observation A.

    WRITE: / '  header order  : gv_seq, gv_airline'.
    WRITE: / '  fg_route adds : gv_city'.
    WRITE: / '  fg_leg   adds : gv_note'.
    WRITE: / '  fg_bare  adds : (nothing - but still carries header)'.

  ENDMETHOD.

*---------------------------------------------------------------------*
* Two route rows each followed by their leg rows, then a third route
* row with no legs at all, then one bare row carrying the minimum
* integer.
*---------------------------------------------------------------------*
  METHOD fill_dataset.

    SKIP.
    WRITE: / '=== build: EXTRACT reads the pointers ==='.

    add_route( iv_airline = 'LH' iv_seq = 1 iv_city = 'Frankfurt' ).
    add_leg(   iv_airline = 'LH' iv_seq = 1 iv_note = 'FRA-JFK' ).
    add_leg(   iv_airline = 'LH' iv_seq = 1 iv_note = 'FRA-LHR' ).

    add_route( iv_airline = 'LH' iv_seq = 2 iv_city = 'Munich' ).
    add_leg(   iv_airline = 'LH' iv_seq = 2 iv_note = 'MUC-FCO' ).

*   Same seq as the LH rows above. This is the row that makes
*   AT NEW gv_seq miss an airline change.
    add_route( iv_airline = 'UA' iv_seq = 2 iv_city = 'Chicago' ).

*   No leg row for UA. So AT fg_route fires for this line while
*   AT fg_route WITH fg_leg does not - the WITH addition is a test on
*   the physically following line, not on the row type alone.

*   Observation B. Built by arithmetic rather than as a literal so
*   there is no question about the literal's own type.
    gv_airline = 'ZZ'.
    gv_seq     = -2147483647.
    gv_seq     = gv_seq - 1.
    gv_city    = 'NOT-IN-FG-BARE'.
    gv_note    = 'NOT-IN-FG-BARE'.

    WRITE: / '  gv_seq immediately BEFORE EXTRACT fg_bare:', gv_seq.

    EXTRACT fg_bare.

    WRITE: / '  extracted. watch what comes back in the LOOP.'.

  ENDMETHOD.

  METHOD add_route.
    gv_airline = iv_airline.
    gv_seq     = iv_seq.
    gv_city    = iv_city.
    EXTRACT fg_route.
  ENDMETHOD.

  METHOD add_leg.
    gv_airline = iv_airline.
    gv_seq     = iv_seq.
    gv_note    = iv_note.
    EXTRACT fg_leg.
  ENDMETHOD.

  METHOD stamp.
    WRITE: /(14) iv_tag.
  ENDMETHOD.

*---------------------------------------------------------------------*
* Observation F. BY names the sort order; STABLE is what makes the
* WITH block in read_dataset meaningful, because a route row and its
* own leg rows tie on every header field.
*---------------------------------------------------------------------*
  METHOD sort_dataset.

    SKIP.
    WRITE: / '=== SORT BY gv_airline gv_seq STABLE ==='.
    WRITE: / '  sort key order  : airline, seq   (this statement)'.
    WRITE: / '  group key order : seq, airline   (header INSERT)'.
    WRITE: / '  STABLE is required: a route row and its legs tie on'.
    WRITE: / '  every header field, and the default sort is unstable.'.

    SORT BY gv_airline gv_seq STABLE.

  ENDMETHOD.

*---------------------------------------------------------------------*
* The single read pass. Observations A, B, D, E, G, H.
*
* The AT blocks are laid out in the order the doc prescribes - AT
* FIRST, the field-group blocks, AT NEW outermost-key-first, the row
* body, AT END OF innermost-key-first, AT LAST - and deliberately NOT
* nested, because "the control structures are specified in accordance
* with the arrangement of the components in the group key and are not
* nested."
*---------------------------------------------------------------------*
  METHOD read_dataset.

    SKIP.
    WRITE: / '=== LOOP: one pass, and it seals the dataset ==='.
    SKIP.

    LOOP.

      AT FIRST.
        stamp( 'AT FIRST' ).
      ENDAT.

      AT fg_route WITH fg_leg.
        stamp( 'AT ROUTE+LEG' ).
        WRITE: 'route that is followed by a leg row'.
      ENDAT.

      AT fg_route.
        stamp( 'AT ROUTE' ).
        WRITE: 'city =', gv_city.
      ENDAT.

      AT fg_leg.
        stamp( 'AT LEG' ).
*       Observation E: gv_city is NOT a component of fg_leg, so LOOP
*       never assigned it on this line. It still holds the value the
*       previous fg_route line put there.
        WRITE: 'note =', gv_note, '| stale gv_city =', gv_city.
      ENDAT.

      AT fg_bare.
        stamp( 'AT BARE' ).
*       Observation A: no INSERT was ever issued for fg_bare, yet
*       gv_seq and gv_airline arrive filled - they come from header.
*       Observation B: gv_seq was -2147483648 at EXTRACT time.
*       Observation E again: gv_city and gv_note are stale from the
*       previous line, and here they are simply wrong.
        WRITE: 'airline =', gv_airline,
               '| gv_seq read back =', gv_seq.
        WRITE: / '               stale gv_city =', gv_city,
               '| stale gv_note =', gv_note.
      ENDAT.

*     Observation D, first half. Key = gv_seq ALONE, because gv_seq is
*     the leftmost component of header. This block is silent at the
*     LH -> UA boundary: seq is 2 on both sides.
*
*     One honest caveat on the LAST row only. After the observation-B
*     substitution its gv_seq is 0, i.e. all zero bytes, and the doc
*     says "Components whose content is hexadecimal 0 are not included
*     as a group break criterion." So whether this block fires for the
*     fg_bare row is decided by that rule, not by the key order being
*     demonstrated here. The printed output is the authority; this
*     file does not predict it.
      AT NEW gv_seq.
        stamp( '> NEW SEQ' ).
        WRITE: 'seq =', gv_seq.
      ENDAT.

*     Observation D, second half. Key = gv_seq + gv_airline, because
*     gv_seq sits to the LEFT of gv_airline in header. This fires
*     twice inside LH, once per seq value - not once per airline.
      AT NEW gv_airline.
        stamp( '>> NEW AIRLINE' ).
        WRITE: 'airline =', gv_airline, '(within seq', gv_seq, ')'.
      ENDAT.

      WRITE: /(14) 'row', gv_airline, gv_seq, gv_city, gv_note.

*     Observation G. sum( ) over the (seq, airline) group.
      AT END OF gv_airline.
        stamp( '<< END AIRLINE' ).
        WRITE: 'sum(gv_seq) =', sum(gv_seq).
      ENDAT.

*     cnt( ) over the seq group. For seq = 2 this is 2, because that
*     group spans LH and UA - the key-order fact again, from the
*     aggregate side.
      AT END OF gv_seq.
        stamp( '< END SEQ' ).
        WRITE: 'cnt(gv_airline) =', cnt(gv_airline),
               '| sum(gv_seq) =', sum(gv_seq).
      ENDAT.

      AT LAST.
        stamp( 'AT LAST' ).
        WRITE: 'cnt(gv_airline) =', cnt(gv_airline),
               '| sum(gv_seq) =', sum(gv_seq).
      ENDAT.

    ENDLOOP.

*   Observation H. 0 = "The loop was run at least once.",
*   4 = "The loop was not run at all."
    SKIP.
    WRITE: / 'sy-subrc after ENDLOOP:', sy-subrc.

  ENDMETHOD.

ENDCLASS.

*&---------------------------------------------------------------------*
*& THE FOUR UNCATCHABLE EXCEPTIONS - REFERENCE ONLY, DO NOT UNCOMMENT
*&
*& None of these can be demonstrated in a program that has to keep
*& running. There is no catchable exception class anywhere in this
*& family: every mistake below is a short dump in ST22.
*&
*& 1. A local data object in a field group.
*&      METHOD something.
*&        DATA lv_local TYPE i.
*&        INSERT lv_local INTO header.   "EXTRACT_INSERT_LOCAL_DATA
*&      ENDMETHOD.
*&    "Specifying local data objects raises an exception." Note that
*&    this is the reason the four variables in this report are global
*&    even though nothing outside the local class reads them.
*&
*& 2. Growing a field group after it has been extracted.
*&      INSERT gv_city INTO fg_route.
*&      EXTRACT fg_route.
*&      INSERT gv_note INTO fg_route.   "INSERT_INTO_LOCKED_FIELD_GROUP
*&    "Additional components can be added to a field group until the
*&    first corresponding line with EXTRACT is appended to the extract
*&    dataset." header is stricter still: it locks as soon as ANY
*&    field group is extracted, because it is part of all of them.
*&
*& 3. Extracting after the dataset has been read or sorted.
*&      SORT BY gv_airline.
*&      EXTRACT fg_route.              "EXTRACT_AFTER_SORT/LOOP
*&    Both SORT and LOOP end construction. There is no reopen, and
*&    "The content of the extract dataset cannot be deleted
*&    explicitly." - so a program that needs two passes over different
*&    data needs an internal table, not an extract.
*&
*& 4. Nesting the read loop.
*&      LOOP.
*&        LOOP.                        "LOOP_WITHIN_LOOP
*&        ENDLOOP.
*&      ENDLOOP.
*&    "LOOP blocks that read the extract dataset must not be nested."
*&    SORT inside the loop is SORT_WITHIN_LOOP, same idea.
*&---------------------------------------------------------------------*

START-OF-SELECTION.

  WRITE: / 'YDJ_EXTRACT_DATASET_DEMO - obsolete statements, read the'.
  WRITE: / 'README before copying anything out of this file.'.
  SKIP.

  lcl_demo=>build_field_groups( ).
  lcl_demo=>fill_dataset( ).
  lcl_demo=>sort_dataset( ).
  lcl_demo=>read_dataset( ).

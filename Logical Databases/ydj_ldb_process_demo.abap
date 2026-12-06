*&---------------------------------------------------------------------*
*& Report YDJ_LDB_PROCESS_DEMO
*&---------------------------------------------------------------------*
*& Logical databases - reading the SAP-delivered demo logical database
*& F1S through the function module LDB_PROCESS, without linking this
*& program to it.
*&
*& WHY THIS FORM AND NOT A LINKED REPORT WITH GET EVENT BLOCKS
*&
*&   The classic form of this demo cannot be a file. Linking a report
*&   to a logical database is a PROGRAM ATTRIBUTE maintained in SE38 /
*&   ADT, not a statement, so a report using NODES / GET / REJECT /
*&   CHECK SELECT-OPTIONS does not compile until somebody sets that
*&   attribute by hand. This program therefore uses the other door,
*&   which needs nothing but the logical database to exist:
*&
*&     "The function module LDB_PROCESS can be used to access existing
*&      logical databases. This function module can be also called
*&      from a method."
*&
*&   The classic statements are shown as commented reference blocks at
*&   the end of this file rather than faked.
*&
*& WHAT IS OBSERVED
*&
*&   PROBE 1 - read depth comes from CALLBACK, not from the structure.
*&     Only the root node SPFLI gets a callback entry, so only SPFLI is
*&     read, even though F1S has SFLIGHT and SBOOK below it:
*&       "If the function module LDB_PROCESS is used for calls, the
*&        read depth is determined by the node name passed to the
*&        parameter CALLBACK."
*&     Both moments are requested for SPFLI (GET and GET_LATE), and the
*&     callback reports which one it is from EVT - G or L. Whether the
*&     GET LATE callback still fires when no subordinate node was
*&     requested at all is not stated in the documentation, so this
*&     program does not predict it - the printed counter is the answer.
*&
*&   PROBE 2 - the CHECK parameter prunes a subtree.
*&     SFLIGHT is added to CALLBACK, so the flights of each connection
*&     are read as well. The SPFLI callback then clears CHECK once
*&     P_MAX connections have been seen:
*&       "When the subroutine is called, the parameter is given the
*&        value X. If the parameter is initial when the subroutine is
*&        exited, this indicates that the entire lower subtree should
*&        not be processed using LDB_PROCESS."
*&     The SFLIGHT counter printed afterwards is the evidence: flights
*&     arrive for the first P_MAX connections and for no others.
*&
*&   PROBE 3 - the second consecutive call is the probe.
*&     Probe 2 is already the second LDB_PROCESS call for F1S in this
*&     session, and that may legitimately fail:
*&       "For non-adjusted logical databases, the function module does
*&        not allow the same logical database to be called more than
*&        once in a row."
*&     Whether F1S has the subroutine LDB_PROCESS_INIT is a property of
*&     SAPDBF1S, not of this program, so nothing here predicts the
*&     outcome. Both calls print their own SY-SUBRC and the mapped
*&     exception name.
*&
*& SCOPE
*&   0 database writes, 0 COMMIT WORK, 0 locks, 0 ENQUEUE, 0 dynpros of
*&   its own, 0 TRY (every failure here is a non-class-based exception
*&   of CALL FUNCTION). The only database reads are the ones F1S makes
*&   on behalf of this program.
*&---------------------------------------------------------------------*
REPORT ydj_ldb_process_demo.

* Declared only so that the selection criterion below has something to
* refer to. It is NOT an interface work area: the documentation states
* that a caller of LDB_PROCESS and the program holding the callback
* routine "do not need to declare any interface work areas using NODES
* or TABLES".
DATA gs_spfli TYPE spfli.

SELECT-OPTIONS s_carr FOR gs_spfli-carrid.
PARAMETERS     p_max  TYPE i DEFAULT 3.

* Table types for the two TABLES parameters of LDB_PROCESS. LDBCB and
* RSPARAMS are the SAP-delivered line structures named in the
* documentation; only the table types are local.
TYPES ty_callback TYPE STANDARD TABLE OF ldbcb    WITH EMPTY KEY.
TYPES ty_sel      TYPE STANDARD TABLE OF rsparams WITH EMPTY KEY.

* Counters live in the global declaration part on purpose. The callback
* routines below are subroutines, so DATA inside them would be local
* and would start again from the initial value on every call.
DATA gv_spfli_g   TYPE i.
DATA gv_spfli_l   TYPE i.
DATA gv_sflight_g TYPE i.
DATA gv_pruned    TYPE i.

CLASS lcl_demo DEFINITION.
  PUBLIC SECTION.
    CLASS-METHODS main.
  PRIVATE SECTION.
    CLASS-METHODS build_selections
      RETURNING VALUE(rt_sel) TYPE ty_sel.
    CLASS-METHODS call_f1s
      IMPORTING it_callback   TYPE ty_callback
                it_sel        TYPE ty_sel
      RETURNING VALUE(rv_sub) TYPE sy-subrc.
    CLASS-METHODS exception_name
      IMPORTING iv_sub         TYPE sy-subrc
      RETURNING VALUE(rv_name) TYPE string.
    CLASS-METHODS reset_counters.
    CLASS-METHODS probe_1_root_only.
    CLASS-METHODS probe_2_with_prune.
ENDCLASS.

CLASS lcl_demo IMPLEMENTATION.

  METHOD reset_counters.
    CLEAR gv_spfli_g.
    CLEAR gv_spfli_l.
    CLEAR gv_sflight_g.
    CLEAR gv_pruned.
  ENDMETHOD.

  METHOD build_selections.
*   One row per line of the selection table, under the name of the
*   SELECTION CRITERION OF THE LOGICAL DATABASE - not the name used in
*   this program. KIND = 'S' marks a selection criterion.
*     "The data is passed in the same way as when using the addition
*      WITH SELECTION-TABLE in a program call using SUBMIT."
    DATA ls_sel  TYPE rsparams.
    DATA ls_carr LIKE LINE OF s_carr.

    LOOP AT s_carr INTO ls_carr.
      CLEAR ls_sel.
      ls_sel-selname = 'CARRID'.
      ls_sel-kind    = 'S'.
      MOVE-CORRESPONDING ls_carr TO ls_sel.
      APPEND ls_sel TO rt_sel.
    ENDLOOP.
  ENDMETHOD.

  METHOD exception_name.
    CASE iv_sub.
      WHEN 0. rv_name = `OK`.
      WHEN 2. rv_name = `LDB_NOT_REENTRANT`.
      WHEN 3. rv_name = `LDB_ALREADY_RUNNING`.
      WHEN 4. rv_name = `LDB_SELECTIONS_NOT_ACCEPTED`.
      WHEN OTHERS. rv_name = `OTHERS (see the function module's own documentation)`.
    ENDCASE.
  ENDMETHOD.

  METHOD call_f1s.
*   Non-class-based exceptions only - there is nothing here a TRY block
*   could catch.
*
*   The two tables are copied into local variables because CALLBACK and
*   SELECTIONS are TABLES parameters of the function module, which are
*   changeable, while the IMPORTING parameters of this method are not.
    DATA lt_cb  TYPE ty_callback.
    DATA lt_sel TYPE ty_sel.

    lt_cb  = it_callback.
    lt_sel = it_sel.

    CALL FUNCTION 'LDB_PROCESS'
      EXPORTING
        ldbname                     = 'F1S'
      TABLES
        callback                    = lt_cb
        selections                  = lt_sel
      EXCEPTIONS
        ldb_not_reentrant           = 2
        ldb_already_running         = 3
        ldb_selections_not_accepted = 4
        OTHERS                      = 9.

    rv_sub = sy-subrc.
  ENDMETHOD.

  METHOD probe_1_root_only.
    DATA lt_cb  TYPE ty_callback.
    DATA ls_cb  TYPE ldbcb.
    DATA lv_sub TYPE sy-subrc.
    DATA lv_exc TYPE string.

    reset_counters( ).

    ls_cb-ldbnode  = 'SPFLI'.
    ls_cb-get      = 'X'.
    ls_cb-get_late = 'X'.
    ls_cb-cb_prog  = sy-repid.
    ls_cb-cb_form  = 'CALLBACK_SPFLI'.
    APPEND ls_cb TO lt_cb.

    WRITE: / 'PROBE 1 - CALLBACK names SPFLI only'.
    ULINE.

    DATA(lt_sel) = build_selections( ).
    lv_sub = call_f1s( it_callback = lt_cb
                       it_sel      = lt_sel ).
    lv_exc = exception_name( lv_sub ).

    SKIP.
    WRITE: / 'SY-SUBRC after LDB_PROCESS :', lv_sub, lv_exc.
    WRITE: / 'SPFLI  callbacks, evt = G  :', gv_spfli_g.
    WRITE: / 'SPFLI  callbacks, evt = L  :', gv_spfli_l.
    WRITE: / 'SFLIGHT callbacks          :', gv_sflight_g,
             '<- no CALLBACK row, so the node is not requested'.
    SKIP.
  ENDMETHOD.

  METHOD probe_2_with_prune.
    DATA lt_cb  TYPE ty_callback.
    DATA ls_cb  TYPE ldbcb.
    DATA lv_sub TYPE sy-subrc.
    DATA lv_exc TYPE string.

    reset_counters( ).

    ls_cb-ldbnode  = 'SPFLI'.
    ls_cb-get      = 'X'.
    ls_cb-get_late = 'X'.
    ls_cb-cb_prog  = sy-repid.
    ls_cb-cb_form  = 'CALLBACK_SPFLI'.
    APPEND ls_cb TO lt_cb.

    CLEAR ls_cb.
    ls_cb-ldbnode = 'SFLIGHT'.
    ls_cb-get     = 'X'.
    ls_cb-cb_prog = sy-repid.
    ls_cb-cb_form = 'CALLBACK_SFLIGHT'.
    APPEND ls_cb TO lt_cb.

    WRITE: / 'PROBE 2 - CALLBACK names SPFLI and SFLIGHT,'.
    WRITE: / '          and the SPFLI callback clears CHECK after',
             p_max, 'connections'.
    ULINE.

    DATA(lt_sel) = build_selections( ).
    lv_sub = call_f1s( it_callback = lt_cb
                       it_sel      = lt_sel ).
    lv_exc = exception_name( lv_sub ).

    SKIP.
    WRITE: / 'SY-SUBRC after LDB_PROCESS :', lv_sub, lv_exc.
    WRITE: / 'SPFLI  callbacks, evt = G  :', gv_spfli_g.
    WRITE: / 'SPFLI  callbacks, evt = L  :', gv_spfli_l.
    WRITE: / 'SFLIGHT callbacks          :', gv_sflight_g.
    WRITE: / 'Subtrees pruned by CHECK   :', gv_pruned.
    SKIP.
  ENDMETHOD.

  METHOD main.
    WRITE: / 'Logical database F1S read through LDB_PROCESS.'.
    WRITE: / 'This program is NOT linked to F1S in its attributes.'.
    SKIP.
    probe_1_root_only( ).
    probe_2_with_prune( ).
    WRITE: / 'PROBE 3 - the second call above WAS the reentrancy test.'.
    WRITE: / '          A non-zero SY-SUBRC on probe 2 with'.
    WRITE: / '          LDB_NOT_REENTRANT means SAPDBF1S has no'.
    WRITE: / '          LDB_PROCESS_INIT subroutine. That is a'.
    WRITE: / '          property of the logical database, not a bug'.
    WRITE: / '          in this report.'.
  ENDMETHOD.

ENDCLASS.

START-OF-SELECTION.
  lcl_demo=>main( ).

*&---------------------------------------------------------------------*
*& Callback routines.
*&
*& They have to be subroutines: the documented interface of a callback
*& routine is a FORM with four USING parameters, so this part of the
*& program cannot be object-oriented however much one would like it to
*& be. Each one serves exactly ONE node, which is what allows WA to be
*& typed - "If the callback routine is used for multiple nodes, the
*& TYPE addition cannot be used."
*&
*& The first parameter is typed LDBN-LDBNODE here, following SAP's own
*& runnable example; the prose of the same documentation set writes
*& LDBCB-LDBNODE.
*&---------------------------------------------------------------------*
FORM callback_spfli USING name  TYPE ldbn-ldbnode
                          wa    TYPE spfli
                          evt   TYPE c
                          check TYPE c.

  CASE evt.
    WHEN 'G'.
      gv_spfli_g = gv_spfli_g + 1.
      WRITE: / 'G', name, wa-carrid, wa-connid, wa-cityfrom, wa-cityto.

*     CHECK arrives with the value X. Clearing it tells LDB_PROCESS not
*     to process the subtree below THIS row - here, the flights of this
*     connection. Only meaningful while EVT = 'G'.
      IF gv_spfli_g > p_max.
        CLEAR check.
        gv_pruned = gv_pruned + 1.
      ENDIF.

    WHEN 'L'.
*     GET LATE: after the subordinate subtree has been processed.
      gv_spfli_l = gv_spfli_l + 1.
      WRITE: / 'L', name, wa-carrid, wa-connid,
               '<- subtree of this row finished'.
  ENDCASE.

ENDFORM.

FORM callback_sflight USING name  TYPE ldbn-ldbnode
                            wa    TYPE sflight
                            evt   TYPE c
                            check TYPE c.

* CHECK is part of the fixed interface and is deliberately not touched
* here: the node below SFLIGHT used by SAP's own F1S examples is SBOOK,
* and SBOOK has no CALLBACK row in either probe, so there is nothing
* left for a prune to prevent.
  gv_sflight_g = gv_sflight_g + 1.
  WRITE: /5 'G', name, wa-carrid, wa-connid, wa-fldate,
            wa-seatsocc, wa-seatsmax.

ENDFORM.

*&---------------------------------------------------------------------*
*& REFERENCE BLOCK - NOT COMPILED, AND NOT COMPILABLE HERE
*&
*& This is the classic half of the topic. None of it can be active in
*& this file, because NODES, GET, REJECT and CHECK SELECT-OPTIONS are
*& only allowed in an executable program whose ATTRIBUTES name a
*& logical database, and an attribute is not a statement. To try it,
*& create a report, enter F1S as its logical database in the program
*& properties, and paste the following:
*&
*&   REPORT ydj_ldb_linked_demo.
*&
*&   NODES: spfli,
*&          sflight,
*&          sbook.
*&
*&   SELECT-OPTIONS s_occ FOR sflight-seatsocc.
*&
*&   START-OF-SELECTION.
*&     WRITE: / 'Start'.
*&
*&   GET spfli.
*&     WRITE: / spfli-carrid, spfli-connid, spfli-cityfrom.
*&
*&   GET sflight.
*&     "Filters rows the logical database has ALREADY read. Binds to
*&     "the GET statement above it, statically, by source position.
*&     CHECK SELECT-OPTIONS.
*&     WRITE: / sflight-fldate, sflight-seatsocc.
*&
*&   GET sbook.
*&     WRITE: / sbook-bookid.
*&     "Abandons this GET event and resumes at a HIGHER node. The
*&     "operand is a character-like data object, so a name that is not
*&     "above the current node is an uncatchable REJECT_TABLE_NOT_FOUND
*&     "at runtime, not a syntax error.
*&     REJECT 'SFLIGHT'.
*&
*&   GET sbook LATE.
*&     "At the end of a hierarchy level every field of the work area is
*&     "set to HEXADECIMAL ZERO - not to its initial value - so do not
*&     "test SBOOK fields with IS INITIAL here.
*&
*&   END-OF-SELECTION.
*&     WRITE: / 'Logical database has finished'.
*&
*& Three things are worth watching in that version and have no
*& equivalent in the LDB_PROCESS form above:
*&
*&   1. Deleting "NODES sbook." removes input fields from the selection
*&      screen, because NODES is also a screen statement.
*&   2. SPFLI and SFLIGHT are read in full even if their GET blocks are
*&      deleted, as long as a GET exists for a node below them.
*&   3. A counter declared with DATA inside a GET block is LOCAL to a
*&      procedure that runs once per row, so it never accumulates.
*&---------------------------------------------------------------------*

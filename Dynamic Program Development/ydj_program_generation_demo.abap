*&---------------------------------------------------------------------*
*& Report YDJ_PROGRAM_GENERATION_DEMO
*&---------------------------------------------------------------------*
*& Dynamic program development - GENERATE SUBROUTINE POOL, the
*& error_handling additions, and the two hard limits of transient
*& program generation.
*&
*&   The probe numbers below are the probe numbers printed by the
*&   report.
*&
*&   1. Generate and call      -> a complete subroutine pool is built
*&      a transient pool          from literals and generated. It has
*&                               the shape SAP's guidelines ask for:
*&                               "a single initial subroutine that
*&                               calls a method of a local class and
*&                               does not contain any other functional
*&                               code." It is then PERFORMed TWICE.
*&                               LOAD-OF-PROGRAM prints once, the
*&                               method prints twice, because "Each
*&                               time a procedure of the same
*&                               compilation unit is called again by a
*&                               caller of the same internal session,
*&                               the event LOAD-OF-PROGRAM is no
*&                               longer raised."
*&   2. One bad line           -> the same source with one unknown
*&                               token. sy-subrc = 4, prog is
*&                               initialized ("the subroutine pool is
*&                               not generated and prog is
*&                               initialized"), and all seven
*&                               error_handling additions are read
*&                               back. Note which one is NOT filled:
*&                               SHORTDUMP-ID belongs to sy-subrc = 8.
*&                               Note also that INCLUDE is filled even
*&                               though there is no include program -
*&                               with a name that "always begins with
*&                               %_".
*&   3. The stale variable     -> THE STAR. One MESSAGE variable, two
*&                               generations: a failing one, then a
*&                               SUCCEEDING one. After the successful
*&                               call the variable still holds the old
*&                               error text, because "If the
*&                               subroutine pool can be generated, the
*&                               content of mess remains unchanged."
*&                               IS NOT INITIAL is therefore not a
*&                               failure test.
*&   4. A 255-character line   -> one source line of 300 characters in
*&                               a table of STRING raises
*&                               CX_SY_GEN_SOURCE_TOO_WIDE. With a
*&                               fixed-length line type this cannot
*&                               happen, which is why the doc states
*&                               the cause as "The source code is in a
*&                               table consisting of strings".
*&   5. The TRDIR pre-check    -> the check INSERT REPORT does not do
*&                               for you: "Any inadvertent overwriting
*&                               can be prevented by checking whether
*&                               the specified name already exists in
*&                               the NAME column of the system table
*&                               TRDIR." Read-only. Two names are
*&                               probed: the current program, and a
*&                               name that should not exist.
*&   6. The 36-pool ceiling    -> MUST RUN LAST. Generates minimal
*&                               pools in a loop until
*&                               CX_SY_GENERATE_SUBPOOL_FULL, and
*&                               prints how many it managed. "In an
*&                               internal session, a maximum of 36
*&                               temporary subroutine pools can be
*&                               created." Probes 1 and 3 have already
*&                               spent some of that budget, so the
*&                               number printed is below 36 - which is
*&                               itself the point.
*&
*& WHAT THIS PROGRAM DELIBERATELY DOES NOT DO
*&   No INSERT REPORT, no DELETE REPORT, no INSERT TEXTPOOL and no
*&   GENERATE DYNPRO appears anywhere in this file. The first writes
*&   to the repository and "can completely overwrite existing programs
*&   without warning"; the other three are documented as for internal
*&   use only or not released for application programming at all.
*&   Probe 5 goes as far as the documented pre-check and stops.
*&
*&   Nothing here can be undone, either: "A temporary subroutine pool
*&   created for an internal session cannot be deleted explicitly. It
*&   remains available from the time it is created up to the point
*&   where the internal session is closed." Ending the session is the
*&   only cleanup, which is why probe 6 is last.
*&
*&   The generated pools use PROGRAM ... REDUCED FUNCTIONALITY, which
*&   is recommended for small pools but "produces a syntax check
*&   warning that indicates that not all ABAP functions are
*&   available". WRITE is available; LOOP AT SCREEN and the built-in
*&   structure syst are not.
*&---------------------------------------------------------------------*
REPORT ydj_program_generation_demo.

TYPES:
  tt_source TYPE STANDARD TABLE OF string WITH EMPTY KEY.

*&---------------------------------------------------------------------*
*& A table of STRING on purpose. The source table must be "a standard
*& table without secondary table keys" with a character-like line type.
*& STRING is the line type where the 255-character rule can actually
*& raise (probe 4); with c LENGTH 255 the limit is unreachable because
*& the line cannot be longer, and "For line types with a fixed length,
*& trailing blanks are ignored".
*&---------------------------------------------------------------------*
CLASS lcl_demo DEFINITION.
  PUBLIC SECTION.
    CLASS-METHODS:
      probe_1_generate_and_call,
      probe_2_one_bad_line,
      probe_3_stale_message,
      probe_4_line_too_wide,
      probe_5_trdir_precheck,
      probe_6_pool_ceiling.
  PRIVATE SECTION.
    CLASS-METHODS:
      good_source  RETURNING VALUE(rt_src) TYPE tt_source,
      bad_source   RETURNING VALUE(rt_src) TYPE tt_source,
      tiny_source  RETURNING VALUE(rt_src) TYPE tt_source.
ENDCLASS.

CLASS lcl_demo IMPLEMENTATION.

  METHOD good_source.
*   A complete ABAP program, "including the program-initiating
*   statement", in the shape the guidelines ask for: one entry FORM
*   that does nothing but call into a local class.
    rt_src = VALUE #(
      ( `PROGRAM subpool REDUCED FUNCTIONALITY.` )
      ( `CLASS lcl_gen DEFINITION.` )
      ( `  PUBLIC SECTION.` )
      ( `    CLASS-METHODS do_work.` )
      ( `ENDCLASS.` )
      ( `CLASS lcl_gen IMPLEMENTATION.` )
      ( `  METHOD do_work.` )
      ( `    WRITE: / '     [generated pool] lcl_gen=>do_work ran'.` )
      ( `  ENDMETHOD.` )
      ( `ENDCLASS.` )
      ( `LOAD-OF-PROGRAM.` )
      ( `  WRITE: / '     [generated pool] LOAD-OF-PROGRAM ran'.` )
      ( `FORM f_entry.` )
      ( `  lcl_gen=>do_work( ).` )
      ( `ENDFORM.` ) ).
  ENDMETHOD.

  METHOD bad_source.
*   Exactly one defect: WRITEE is not a keyword. Everything else is
*   the same program, so the reported line number and token can be
*   checked by eye against this table.
    rt_src = VALUE #(
      ( `PROGRAM subpool REDUCED FUNCTIONALITY.` )
      ( `FORM f_entry.` )
      ( `  WRITEE: / 'this line does not compile'.` )
      ( `ENDFORM.` ) ).
  ENDMETHOD.

  METHOD tiny_source.
    rt_src = VALUE #(
      ( `PROGRAM subpool REDUCED FUNCTIONALITY.` )
      ( `FORM f_dummy.` )
      ( `ENDFORM.` ) ).
  ENDMETHOD.

  METHOD probe_1_generate_and_call.
    DATA(lt_src) = good_source( ).

    GENERATE SUBROUTINE POOL lt_src NAME DATA(lv_prog)
      MESSAGE DATA(lv_msg)
      LINE    DATA(lv_line).

    WRITE: / '--- 1. generate a transient pool, then PERFORM twice ---'.
    WRITE: / 'sy-subrc      :', sy-subrc.
    IF sy-subrc <> 0.
      WRITE: / 'generation failed in line', lv_line, ':', lv_msg.
      RETURN.
    ENDIF.

    WRITE: / 'name returned :', lv_prog.
    WRITE: / 'prefix        :', lv_prog(3), '(reserved for temporary pools)'.

    WRITE: / 'first PERFORM  (expect LOAD-OF-PROGRAM, then do_work):'.
    PERFORM f_entry IN PROGRAM (lv_prog) IF FOUND.
    WRITE: / 'second PERFORM (expect do_work only):'.
    PERFORM f_entry IN PROGRAM (lv_prog) IF FOUND.

    WRITE: / 'The pool was loaded once. IF FOUND is used here because'.
    WRITE: / 'a wrong name without it raises CX_SY_DYN_CALL_ILLEGAL_FORM'.
    WRITE: / 'or CX_SY_PROGRAM_NOT_FOUND - but note that IF FOUND "can'.
    WRITE: / 'trigger the execution of the event block LOAD-OF-PROGRAM'.
    WRITE: / 'even if no subroutine is performed".'.
  ENDMETHOD.

  METHOD probe_2_one_bad_line.
    DATA(lt_src) = bad_source( ).

*   Every verdict below is computed into a variable first. WRITE is a
*   classic statement and its output list is not a functional operand
*   position, so constructor expressions do not belong in it.
    DATA lv_prog_empty TYPE string VALUE 'no'.
    DATA lv_incl_pref  TYPE string VALUE 'no'.
    DATA lv_dump_shown TYPE string VALUE '(unchanged)'.

    GENERATE SUBROUTINE POOL lt_src NAME DATA(lv_prog)
      MESSAGE      DATA(lv_msg)
      INCLUDE      DATA(lv_incl)
      LINE         DATA(lv_line)
      WORD         DATA(lv_word)
      OFFSET       DATA(lv_off)
      MESSAGE-ID   DATA(ls_msgid)
      SHORTDUMP-ID DATA(lv_dumpid).

    IF lv_prog IS INITIAL.
      lv_prog_empty = 'yes'.
    ENDIF.
    IF strlen( lv_incl ) >= 2 AND lv_incl(2) = '%_'.
      lv_incl_pref = 'yes'.
    ENDIF.
    IF lv_dumpid IS NOT INITIAL.
      lv_dump_shown = lv_dumpid.
    ENDIF.

    WRITE: / '--- 2. one unknown token, all seven additions read back ---'.
    WRITE: / 'sy-subrc           :', sy-subrc, '(4 = syntax error)'.
    WRITE: / 'prog IS INITIAL    :', lv_prog_empty.
    WRITE: / 'MESSAGE            :', lv_msg.
    WRITE: / 'INCLUDE            :', lv_incl.
    WRITE: / 'INCLUDE starts %_  :', lv_incl_pref.
    WRITE: / 'LINE               :', lv_line.
    WRITE: / 'WORD               :', lv_word.
    WRITE: / 'OFFSET             :', lv_off.
    WRITE: / 'MESSAGE-ID keyword :', ls_msgid-keyword.
    WRITE: / 'MESSAGE-ID number  :', ls_msgid-msgnumber,
             '(3 chars; TRMSG-MSGNUMBER is 4 - read it with LIKE)'.
    WRITE: / 'SHORTDUMP-ID       :', lv_dump_shown.
    WRITE: / 'SHORTDUMP-ID is empty because this is a SYNTAX error'.
    WRITE: / '(sy-subrc = 4), not a GENERATION error (sy-subrc = 8).'.
  ENDMETHOD.

  METHOD probe_3_stale_message.
*   ONE message variable, reused across two statements. This is the
*   natural shape of a helper method, and it is the trap.
    DATA lv_msg TYPE string.

    DATA(lt_bad)  = bad_source( ).
    DATA(lt_good) = good_source( ).

    WRITE: / '--- 3. the error text that survives a success ---'.

    GENERATE SUBROUTINE POOL lt_bad NAME DATA(lv_prog1) MESSAGE lv_msg.
    WRITE: / 'after the FAILING call   : sy-subrc', sy-subrc.
    WRITE: / '  MESSAGE                :', lv_msg.
    WRITE: / '  name returned          :', lv_prog1, '(initialized)'.

    GENERATE SUBROUTINE POOL lt_good NAME DATA(lv_prog2) MESSAGE lv_msg.
    WRITE: / 'after the SUCCESSFUL call: sy-subrc', sy-subrc.
    WRITE: / '  MESSAGE                :', lv_msg.
    WRITE: / '  name returned          :', lv_prog2.

    WRITE: / 'Same text, after a call that worked. Nothing cleared it:'.
    WRITE: / '"If the subroutine pool can be generated, the content of'.
    WRITE: / 'mess remains unchanged." So IF lv_msg IS NOT INITIAL is a'.
    WRITE: / 'test of history, not of this statement. Test sy-subrc, or'.
    WRITE: / 'test whether prog came back initial.'.
  ENDMETHOD.

  METHOD probe_4_line_too_wide.
    DATA(lt_src) = tiny_source( ).

*   A comment line well over 255 characters. The content is irrelevant
*   - only the width matters - and making it a comment keeps this probe
*   about the length limit rather than about syntax. The exact length is
*   printed rather than asserted here.
    DATA(lv_wide) = |* { repeat( val = 'X' occ = 300 ) }|.
    INSERT lv_wide INTO lt_src INDEX 2.

    WRITE: / '--- 4. a source line longer than 255 characters ---'.
    WRITE: / 'line length:', strlen( lv_wide ).

    TRY.
        GENERATE SUBROUTINE POOL lt_src NAME DATA(lv_prog).
        WRITE: / 'generated, sy-subrc', sy-subrc, 'name', lv_prog.
        WRITE: / 'No exception on this release.'.
      CATCH cx_sy_gen_source_too_wide.
        WRITE: / 'CX_SY_GEN_SOURCE_TOO_WIDE raised, as documented:'.
        WRITE: / '"A line of source code in itab can have no more than'.
        WRITE: / '255 characters."'.
        WRITE: / 'Runtime error GEN_SOURCE_TOO_WIDE. The sibling'.
        WRITE: / 'statements raise different classes for the same'.
        WRITE: / 'mistake: CX_SY_WRITE_SRC_LINE_TOO_LONG for INSERT'.
        WRITE: / 'REPORT, CX_SY_READ_SRC_LINE_TOO_LONG for READ REPORT.'.
    ENDTRY.
  ENDMETHOD.

  METHOD probe_5_trdir_precheck.
*   Read-only. This is the whole of what this program does towards
*   INSERT REPORT: the documented existence check, on two names.
*   PROGNAME, not string: TRDIR-NAME is a fixed-length character
*   column, and the host variable in the WHERE condition should have
*   the column's type rather than rely on a conversion.
    TYPES tt_names TYPE STANDARD TABLE OF progname WITH EMPTY KEY.
    DATA  lt_names  TYPE tt_names.
    DATA  ls_trdir  TYPE trdir.
    DATA  lv_verdict TYPE string.

    WRITE: / '--- 5. the TRDIR check INSERT REPORT does not do ---'.

    APPEND sy-cprog TO lt_names.
    APPEND 'YDJ_NO_SUCH_PROGRAM_PLEASE' TO lt_names.

    LOOP AT lt_names INTO DATA(lv_name).
      CLEAR ls_trdir.

      SELECT SINGLE name, subc, uccheck
        FROM trdir
        WHERE name = @lv_name
        INTO CORRESPONDING FIELDS OF @ls_trdir.

      IF sy-subrc = 0.
        lv_verdict = 'EXISTS - INSERT REPORT would overwrite it'.
      ELSE.
        lv_verdict = 'free - INSERT REPORT would create it'.
      ENDIF.

      WRITE: / 'name    :', lv_name.
      WRITE: / '  type  :', ls_trdir-subc, 'version:', ls_trdir-uccheck.
      WRITE: / '  verdict:', lv_verdict.
    ENDLOOP.

    WRITE: / 'INSERT REPORT itself returns sy-subrc = 0 for BOTH cases:'.
    WRITE: / '"The program specified in prog was successfully created or'.
    WRITE: / 'overwritten." One code, two outcomes, one of them'.
    WRITE: / 'destructive - and no authorization check at all, because'.
    WRITE: / '"The statements for dynamic program development do not'.
    WRITE: / 'perform authorization checks or other checks."'.
  ENDMETHOD.

  METHOD probe_6_pool_ceiling.
*   MUST BE THE LAST PROBE. This spends the rest of the internal
*   session's budget of temporary subroutine pools, and there is no
*   statement that gives any of them back.
    DATA lv_made TYPE i.
    DATA lv_stop TYPE string.

    WRITE: / '--- 6. the 36-pool ceiling (destructive to the session) ---'.

    DATA(lt_src) = tiny_source( ).

    DO 60 TIMES.
      TRY.
          GENERATE SUBROUTINE POOL lt_src NAME DATA(lv_prog).
          IF sy-subrc <> 0.
            lv_stop = |sy-subrc { sy-subrc } after { lv_made } pools|.
            EXIT.
          ENDIF.
          lv_made = lv_made + 1.
        CATCH cx_sy_generate_subpool_full.
          lv_stop = |CX_SY_GENERATE_SUBPOOL_FULL after { lv_made } pools|.
          EXIT.
      ENDTRY.
    ENDDO.

    WRITE: / 'pools created in this probe:', lv_made.
    WRITE: / 'stopped by                 :', lv_stop.
    WRITE: / 'Fewer than the documented limit, because probes 1 and 3'.
    WRITE: / 'already spent part of the budget: "In an internal session,'.
    WRITE: / 'a maximum of 36 temporary subroutine pools can be'.
    WRITE: / 'created." Nothing frees them, so a method that generates a'.
    WRITE: / 'pool per call simply stops working part-way through a'.
    WRITE: / 'session - and works perfectly in every short test.'.
  ENDMETHOD.

ENDCLASS.

START-OF-SELECTION.
  lcl_demo=>probe_1_generate_and_call( ).
  SKIP.
  lcl_demo=>probe_2_one_bad_line( ).
  SKIP.
  lcl_demo=>probe_3_stale_message( ).
  SKIP.
  lcl_demo=>probe_4_line_too_wide( ).
  SKIP.
  lcl_demo=>probe_5_trdir_precheck( ).
  SKIP.
* Last on purpose - see the header block and probe 6 itself.
  lcl_demo=>probe_6_pool_ceiling( ).

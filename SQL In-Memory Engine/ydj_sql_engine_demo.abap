*&---------------------------------------------------------------------*
*& Report YDJ_SQL_ENGINE_DEMO
*&---------------------------------------------------------------------*
*& ABAP SQL in-memory engine - SELECT ... FROM @itab, the expressions
*& the engine can evaluate, and the fact that it evaluates them with
*& SQL semantics rather than ABAP semantics.
*&
*&   The probe numbers below are the probe numbers printed by the
*&   report.
*&
*&   1. Two internal tables   -> a join between TWO internal tables is
*&      in one statement         legal precisely because the engine can
*&                               process it: "Multiple internal tables
*&                               can be specified only if the ABAP SQL
*&                               statement can be processed by the ABAP
*&                               SQL in-memory engine." No database
*&                               table appears, so nothing is
*&                               transported anywhere.
*&   2. ORDER BY a function   -> SELECT - ENDSELECT over an internal
*&                               table, once by the column and once by
*&                               upper( table_line ). "Such a loop is
*&                               not possible with LOOP AT itab", and
*&                               UPPER is on the engine's supported
*&                               list, so the data never leaves the
*&                               application server.
*&   3. SQL DIV/MOD versus    -> THE STAR. The same four operand pairs
*&      ABAP DIV/MOD             evaluated twice in one program: once
*&                               by the in-memory engine as SQL
*&                               functions, once by the ABAP operators
*&                               of the same name. -7 and 3 give
*&                               -2 / -1 in SQL and -3 / 2 in ABAP.
*&                               No database is involved in either
*&                               column: "the same results are produced
*&                               as on the database and not as in the
*&                               corresponding ABAP evaluation."
*&   4. table_line and the    -> an elementary row type is addressed as
*&      mandatory alias          table_line, and an inline declaration
*&                               in INTO needs an alias for it. The
*&                               commented line shows the form that
*&                               does not compile.
*&   5. Can this database     -> CL_ABAP_DBFEATURES with the constant
*&      even take an itab?       ITABS_IN_FROM_CLAUSE. Relevant only on
*&                               the path this demo never takes: when
*&                               the engine declines and the internal
*&                               table has to be shipped to a temporary
*&                               table on the database.
*&
*& ZERO database table access: every statement reads an internal table
*& built from literals. No locks, no COMMIT WORK, no screens. That is
*& deliberate - the whole program is executed by the component it is
*& about.
*&
*& Requires ABAP 7.69 or later (internal table as a data source of
*& SELECT). Probe 5 additionally needs the ITABS_IN_FROM_CLAUSE
*& constant of CL_ABAP_DBFEATURES.
*&
*& WHAT IS DELIBERATELY NOT IN THIS FILE
*&   The most interesting failures of this feature are SYNTAX errors,
*&   so they cannot sit in a program that must activate. Each one is
*&   quoted in README.md section 2 and 7 instead:
*&     - three internal tables in one WITH plus a SUM( )
*&       -> "The last WITH statement accessing three internal tables
*&          is not allowed."
*&     - two internal tables in one WITH plus a UNION
*&       -> "The second WITH statement produces a syntax error."
*&     - the same internal table read twice in a statement that has to
*&       go to the database
*&     - %_HINTS ABAP with any hint at all, because the list of hints
*&       for the engine is empty and "Specifying any hint that is not
*&       listed in the above table leads to a syntax error or an
*&       exception."
*&---------------------------------------------------------------------*
REPORT ydj_sql_engine_demo.

TYPES:
  BEGIN OF ty_carr,
    carrid   TYPE c LENGTH 3,
    carrname TYPE c LENGTH 20,
  END OF ty_carr,
  tt_carr TYPE STANDARD TABLE OF ty_carr WITH EMPTY KEY,

  BEGIN OF ty_conn,
    carrid TYPE c LENGTH 3,
    connid TYPE n LENGTH 4,
    cityto TYPE c LENGTH 20,
  END OF ty_conn,
  tt_conn TYPE STANDARD TABLE OF ty_conn WITH EMPTY KEY,

  BEGIN OF ty_pair,
    a TYPE i,
    b TYPE i,
  END OF ty_pair,
  tt_pair TYPE STANDARD TABLE OF ty_pair WITH EMPTY KEY,

  ty_char1 TYPE c LENGTH 1,
  tt_char1 TYPE STANDARD TABLE OF ty_char1 WITH EMPTY KEY,

  tt_int   TYPE STANDARD TABLE OF i WITH EMPTY KEY.

*&---------------------------------------------------------------------*
*& Every table above uses WITH EMPTY KEY on purpose. The FROM @itab
*& documentation: "The internal tables should have an explicitly
*& defined primary key, which can also be empty. Generic primary keys
*& and standard keys are not evaluated in reads and a syntax check
*& warning occurs." An empty key is explicit; saying nothing is not.
*&---------------------------------------------------------------------*
CLASS lcl_demo DEFINITION.
  PUBLIC SECTION.
    CLASS-METHODS:
      probe_1_two_itabs,
      probe_2_order_by_function,
      probe_3_div_mod,
      probe_4_table_line,
      probe_5_db_feature.
ENDCLASS.

CLASS lcl_demo IMPLEMENTATION.

*&---------------------------------------------------------------------*
*& 1. Two internal tables in one statement
*&---------------------------------------------------------------------*
  METHOD probe_1_two_itabs.

    DATA(lt_carr) = VALUE tt_carr(
      ( carrid = 'LH' carrname = 'Lufthansa' )
      ( carrid = 'AA' carrname = 'American Airlines' )
      ( carrid = 'UA' carrname = 'United Airlines' ) ).

    DATA(lt_conn) = VALUE tt_conn(
      ( carrid = 'LH' connid = '0400' cityto = 'NEW YORK' )
      ( carrid = 'LH' connid = '0402' cityto = 'FRANKFURT' )
      ( carrid = 'AA' connid = '0017' cityto = 'SAN FRANCISCO' ) ).

    " A join between two internal tables and NO database table. The
    " engine can process joins of internal tables, which is the only
    " reason naming two internal tables here is legal at all. An alias
    " is mandatory for each one.
    " The sort uses the SELECT-list ALIASES, not c~carrid: the ORDER BY
    " documentation defines a sort column as a column name, an alias or a
    " position, and carrid alone would be ambiguous across two sources.
    SELECT c~carrid   AS carrid,
           c~carrname AS carrname,
           f~connid   AS connid,
           f~cityto   AS cityto
      FROM @lt_carr AS c
           INNER JOIN @lt_conn AS f ON c~carrid = f~carrid
      ORDER BY carrid, connid
      INTO TABLE @DATA(lt_join).

    WRITE: / '--- 1. two internal tables joined in the engine ---'.
    WRITE: / 'rows returned:', lines( lt_join ).

    LOOP AT lt_join INTO DATA(ls_join).
      WRITE: / ls_join-carrid, ls_join-connid, ls_join-carrname,
               ls_join-cityto.
    ENDLOOP.

    " UA has no connection and is absent: an inner join, evaluated by
    " the engine, with exactly the semantics the database would give.
    WRITE: / 'UA is absent - inner join semantics, no database.'.

  ENDMETHOD.

*&---------------------------------------------------------------------*
*& 2. ORDER BY a function of a column
*&---------------------------------------------------------------------*
  METHOD probe_2_order_by_function.

    DATA lv_ch  TYPE ty_char1.
    DATA lv_bin TYPE string.
    DATA lv_ins TYPE string.

    DATA(lt_ch) = VALUE tt_char1( ( 'B' ) ( 'a' ) ( 'A' ) ( 'b' ) ).

    WRITE: / '--- 2. ORDER BY table_line vs ORDER BY upper( ) ---'.

    SELECT *
      FROM @lt_ch AS tab
      ORDER BY table_line
      INTO @lv_ch.
      lv_bin = lv_bin && lv_ch.
    ENDSELECT.

    SELECT *
      FROM @lt_ch AS tab
      ORDER BY upper( table_line )
      INTO @lv_ch.
      lv_ins = lv_ins && lv_ch.
    ENDSELECT.

    WRITE: / 'ORDER BY table_line       :', lv_bin.
    WRITE: / 'ORDER BY upper(table_line):', lv_ins.
    WRITE: / 'Neither order is reachable with LOOP AT. UPPER is on the'.
    WRITE: / 'engine list, so no data was transported anywhere.'.

  ENDMETHOD.

*&---------------------------------------------------------------------*
*& 3. SQL DIV/MOD versus ABAP DIV/MOD
*&---------------------------------------------------------------------*
  METHOD probe_3_div_mod.

    DATA lv_abap_div TYPE i.
    DATA lv_abap_mod TYPE i.

    DATA(lt_pair) = VALUE tt_pair(
      ( a =  7  b =  3 )
      ( a = -7  b =  3 )
      ( a =  7  b = -3 )
      ( a = -7  b = -3 ) ).

    " div( ) and mod( ) are both on the engine's supported list, so
    " this statement is evaluated on the application server - and
    " evaluated with SQL semantics, not ABAP semantics. Note the
    " blanks inside the parentheses: they are required.
    SELECT p~a AS a,
           p~b AS b,
           div( p~a, p~b ) AS sql_div,
           mod( p~a, p~b ) AS sql_mod
      FROM @lt_pair AS p
      ORDER BY a, b
      INTO TABLE @DATA(lt_sql).

    WRITE: / '--- 3. SQL div/mod vs ABAP DIV/MOD ---'.
    WRITE: /     '     a      b', 'sql_div', 'sql_mod',
                 'abap_div', 'abap_mod'.

    LOOP AT lt_sql INTO DATA(ls_sql).
      lv_abap_div = ls_sql-a DIV ls_sql-b.
      lv_abap_mod = ls_sql-a MOD ls_sql-b.
      WRITE: / ls_sql-a, ls_sql-b, ls_sql-sql_div, ls_sql-sql_mod,
               lv_abap_div, lv_abap_mod.
    ENDLOOP.

    WRITE: / 'Rows 2 and 4 disagree. SQL assigns the sign after'.
    WRITE: / 'dividing the amounts; the ABAP MOD operator "only'.
    WRITE: / 'produces positive results". Same program, same server,'.
    WRITE: / 'same spelling, two answers.'.

  ENDMETHOD.

*&---------------------------------------------------------------------*
*& 4. table_line and the mandatory alias
*&---------------------------------------------------------------------*
  METHOD probe_4_table_line.

    DATA(lt_vals) = VALUE tt_int( ( 4 ) ( 1 ) ( 9 ) ).

    " The single column of an elementary row type is addressed as
    " table_line. The alias is not cosmetic: without it, an inline
    " declaration in INTO has no name to derive a component from.
    "
    "   SELECT table_line FROM @lt_vals AS v
    "     INTO TABLE @DATA(lt_x).          "<== does not compile
    "
    SELECT table_line AS val
      FROM @lt_vals AS v
      ORDER BY table_line DESCENDING
      INTO TABLE @DATA(lt_sorted).

    WRITE: / '--- 4. table_line, aliased, sorted descending ---'.
    LOOP AT lt_sorted INTO DATA(ls_val).
      WRITE: / ls_val-val.
    ENDLOOP.

  ENDMETHOD.

*&---------------------------------------------------------------------*
*& 5. Could this database take an internal table at all?
*&---------------------------------------------------------------------*
  METHOD probe_5_db_feature.

    DATA(lv_supported) = cl_abap_dbfeatures=>use_features(
      requested_features =
        VALUE #( ( cl_abap_dbfeatures=>itabs_in_from_clause ) ) ).

    WRITE: / '--- 5. ITABS_IN_FROM_CLAUSE on this database ---'.
    WRITE: / 'supported:', lv_supported.
    WRITE: / 'This matters only when the engine DECLINES a statement'.
    WRITE: / 'and the internal table has to be shipped to a temporary'.
    WRITE: / 'table. If it is not supported, that attempt raises'.
    WRITE: / 'CX_SY_SQL_UNSUPPORTED_FEATURE at runtime. None of the'.
    WRITE: / 'probes above take that path.'.

  ENDMETHOD.

ENDCLASS.

START-OF-SELECTION.

  WRITE: / 'YDJ_SQL_ENGINE_DEMO - ABAP SQL in-memory engine'.
  WRITE: / 'No database table is read by this program.'.
  SKIP.

  lcl_demo=>probe_1_two_itabs( ).
  SKIP.
  lcl_demo=>probe_2_order_by_function( ).
  SKIP.
  lcl_demo=>probe_3_div_mod( ).
  SKIP.
  lcl_demo=>probe_4_table_line( ).
  SKIP.
  lcl_demo=>probe_5_db_feature( ).

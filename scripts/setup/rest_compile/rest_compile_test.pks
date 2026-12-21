create or replace package rest_compile_test is
    --%suite(Tests for rest_compile package)
    --%rollback(manual)

    --%beforeall
    procedure setup_suite;

    --%aftereach
    procedure teardown_test;

    --%test(NULL input returns empty_clob)
    procedure null_returns_empty_clob;

    --%test(normalizes CRLF and CR to LF)
    procedure normalizes_newlines;

    --%test(trims trailing whitespace and ensures exactly one trailing LF)
    procedure trims_and_appends_one_lf;

    -------

    --%test(NULL input returns empty array)
    procedure null_returns_empty;

    --%test(Single line without LF returns one element)
    procedure single_line_no_lf;

    --%test(Two lines separated by LF)
    procedure two_lines_with_lf;

    --%test(Handles empty lines)
    procedure empty_line_in_between;

    -------

    --%test(returns true for NULL and whitespace-only lines)
    procedure null_and_blank;

    --%test(returns true for known SQL*Plus directives, case-insensitive, with optional leading spaces)
    procedure directives_are_true;

    --%test(returns false for non-directive SQL and for the slash terminator line)
    procedure non_directives_are_false;

    --%test(only exact prefixes match: e.g. "SETX" is not "SET ")
    procedure prefix_boundary_cases;

    ------
    --%test(creates a temporary CLOB when target is NULL and appends line + newline)
  procedure creates_and_appends_first_line;

  --%test(appends multiple lines, each terminated by LF)
  procedure appends_multiple_lines;

  --%test(appends an empty string as just a newline)
  procedure appends_empty_line;

  --%test(accepts NULL line and still appends a newline)
  procedure appends_null_line_as_newline;


  -------

  --%test(ignores SQL*Plus directives)
  procedure ignores_sqlplus_directives;

  --%test(splits simple DDL by semicolon)
  procedure splits_simple_ddl;

  --%test(collects declare/begin/end block as one statement)
  procedure collects_plsql_block;

  --%test(collects a local function before the outer DECLARE BEGIN as one statement)
  procedure collects_local_function_before_outer_begin;

  --%test(collects nested anonymous block with exception section as one statement)
  procedure collects_nested_anonymous_block;

  --%test(collects create or replace unit terminated by slash line)
  procedure collects_cor_terminated_by_slash;

  --%test(collects simple DDL terminated by slash line)
  procedure collects_simple_ddl_terminated_by_slash;

  --%test(does not terminate on semicolons inside string literals)
  procedure ignores_semicolon_in_string;

  --%test(does not terminate on semicolons inside quoted string literals)
  procedure ignores_semicolon_in_quoted_string;

  --%test(does not terminate on semicolons inside block comments)
  procedure ignores_semicolon_in_block_comment;

  --%test(does not terminate on semicolons inside line comments)
  procedure ignores_semicolon_in_line_comment;

  --%test(collects anonymous block with multiline comment markers as one statement)
  procedure collects_anonymous_block_with_multiline_comment;

  --%test(collects nested anonymous block with line comment before nested begin)
  procedure collects_nested_block_after_line_comment;

  --%test(skips leading multiline comment before first statement)
  procedure skips_leading_multiline_comment_before_statement;

  --%test(executes nested anonymous block as a single statement)
  procedure runs_nested_anonymous_block;

  --%test(executes anonymous block with multiline comment markers as a single statement)
  procedure runs_anonymous_block_with_multiline_comment;

  --%test(executes simple DDL with trailing semicolons)
  procedure runs_simple_ddl_with_trailing_semicolons;

  --%test(executes simple DDL with slash terminator)
  procedure runs_simple_ddl_with_slash_terminator;

  --%test(processes plain blob payloads)
  procedure runs_plain_blob_payload;

  --%test(processes zipped payload with a single sql file)
  procedure runs_single_file_zip_payload;

  --%test(rejects zipped payloads with multiple files)
  procedure rejects_multi_file_zip_payload;

  --%test(rejects invalid zip payloads declared as zip)
  procedure rejects_invalid_zip_payload;

  --%test(a compile error (ORA-24344) is a warning: the next statement still runs and the response is success with the compile problems)
  procedure compile_error_is_warning_and_next_statement_runs;

  --%test(ends create or replace view/synonym at the semicolon, without a slash line, like SQL*Plus)
  procedure splits_create_non_plsql_units_on_semicolon;

  --%test(create or replace PL/SQL units still need the slash line)
  procedure create_plsql_units_still_need_slash;

  --%test(create or replace view ending with a semicolon and no slash line creates the view)
  procedure runs_create_view_without_slash;

  --%test(an unterminated statement at the end of a file is not run but reported as a warning)
  procedure reports_unterminated_leftover;

  --%test(a view with a WITH FUNCTION/PROCEDURE clause waits for the slash line, like SQL*Plus)
  procedure view_with_plsql_declarations_needs_slash;

  --%test(a view with a WITH FUNCTION clause and a slash line creates the view)
  procedure runs_view_with_plsql_declarations;

  --%test(block comments in the create header do not hide the object kind)
  procedure create_kind_ignores_block_comments;

  --%test(create or replace package at the end of a line and body on the next is a package body)
  procedure package_body_keyword_on_next_line;

  --%test(only create mle module needs the slash line, create mle env ends at the semicolon)
  procedure only_mle_module_needs_slash;

  --%test(plain create of PL/SQL units (no or replace) also needs the slash line)
  procedure plain_create_plsql_units_need_slash;

  --%test(an open statement at the end of an included file does not run into the next file and is reported with the included file's name)
  procedure file_end_marker_ends_included_file;

  --%test(the file-end marker ends an open block, comment or string, and is never part of a statement)
  procedure file_end_marker_resets_parser_state;

  --%test(an anonymous block without a slash line at the end of the payload is not run, like SQL*Plus)
  procedure anonymous_block_without_slash_at_end_is_incomplete;

  --%test(an anonymous block without a slash line that takes in further code after its END; is marked BLOCK_OVERRUN)
  procedure anonymous_block_taking_in_code_is_block_overrun;

  --%test(an anonymous block without a slash line that took in code up to a later slash line runs as one buffer and fails: ERROR with the taken-in lines, success false, the run stops)
  procedure anonymous_block_taking_in_code_up_to_slash_fails;

  --%test(an anonymous block without a slash line that took in code up to a file-end marker is not run: ERROR with the file name, success false)
  procedure anonymous_block_taking_in_code_at_marker_fails;

  --%test(a create after an anonymous block without a slash line does not end the block at its semicolon)
  procedure create_after_unslashed_block_does_not_end_it;

  --%test(a block that starts with a <<label>> is an anonymous block and needs the slash line)
  procedure labeled_block_needs_slash;

  --%test(local subprograms with IS/AS on a later line, forward declarations and nested local functions do not close an anonymous block)
  procedure local_subprogram_headers_do_not_close_block;

  --%test(a valid block with a slash line runs even when the splitter miscounts its END)
  procedure block_miscounted_but_slashed_runs;

  --%test(the END of a CASE expression or statement does not close an anonymous block)
  procedure case_expression_does_not_close_block;

  --%test(a CASE right after the END of another CASE expression, with only a comma, operator or parenthesis between them, is tracked and its END does not close the block)
  procedure case_after_end_of_case_expression_is_tracked;

  --%test(a column, alias or quoted identifier called BEGIN in plain SQL opens no block, so the statement and the next one run)
  procedure begin_identifier_in_sql_opens_no_block;

  --%test(a period line ends the buffer without running it, like SQL*Plus, and is reported as a warning)
  procedure period_line_ends_buffer_without_running;

  --%test(an anonymous block without a slash line at a file-end marker is not run but reported as a warning with the file name)
  procedure anonymous_block_without_slash_at_marker_is_warning;

  --%test(an anonymous block with a slash line runs, and the statement after it runs too)
  procedure anonymous_block_with_slash_runs;

  ---- request log (#132)
  -- these tests replace rest_compile_config with a known test token and
  -- restore the original spec afterwards
  procedure install_test_token;
  procedure restore_client_token;

  --%test(the request log has no CLOB, BLOB or other column that could hold request content)
  procedure request_log_holds_no_content;

  --%test(a successful compile writes one log row with endpoint, file name, payload size, SHA-256 of the payload, result SUCCESS, status 200, client and remote IP)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure compile_logs_success_row;

  --%test(a compile with an empty body logs payload size 0 and the SHA-256 of the empty payload)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure empty_compile_logs_zero_size;

  --%test(with OAuth, the client_id ORDS gives as :current_user is logged as the client's name; token-only installs pass)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure oauth_client_logged_by_name;

  --%test(a failing compile writes one log row with result ERROR and the HTTP status of the response)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure failing_compile_logs_error_row;

  --%test(a compile with a wrong client token writes one log row with result ERROR and status 401)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure wrong_token_logs_401_row;

  --%test(a schema compile writes one log row with endpoint compileschema and no payload)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure compile_schema_logs_row;

  --%test(a schema compile with an invalid enable-warnings value writes one log row with result ERROR and status 400)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure compile_schema_invalid_warnings_logs_400_row;

  --%test(an impapp request with a wrong client token writes one log row with endpoint impapp, result ERROR and status 401)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure impapp_wrong_token_logs_401_row;

  --%test(an rmstaticfile request with a wrong client token writes one log row with endpoint rmstaticfile, the file name, result ERROR and status 401)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure rmstaticfile_wrong_token_logs_401_row;

  --%test(a request with a wrong client token is answered with the rejection shape: success false, error Unauthorized, status 401 and a message)
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure wrong_token_answers_unauthorized_json;

  --%test(a client token longer than any real one (64 characters) is answered with 401, not with an error (#71))
  --%beforetest(install_test_token)
  --%aftertest(restore_client_token)
  procedure long_token_answers_unauthorized_json;

  ---- impapp target (#131)
  --%test(impapp with a target_workspace other than the module's own answers 400 naming the expected workspace and imports nothing)
  procedure impapp_rejects_other_workspace;

  --%test(impapp with a target_schema other than the module's own answers 400 naming the expected schema and imports nothing)
  procedure impapp_rejects_other_schema;

  --%test(impapp without a target imports into the module's own workspace and schema)
  procedure impapp_without_target_uses_own_workspace_and_schema;

  --%test(impapp with the module's own workspace and schema as target, in any case, imports there)
  procedure impapp_with_matching_target_uses_own_workspace_and_schema;

  ---- OAuth module binding (#133)
  --%test(with OAuth installed, the privilege DBFLOW_REST_COMPILE_API_PRIV protects the module com.dbflow.deploy; token-only installs pass)
  procedure oauth_privilege_protects_deploy_module;

  ---- statement_preview redaction (#133)
  --%test(statement_preview hides the quoted password after IDENTIFIED BY)
  procedure preview_redacts_identified_by_quoted;

  --%test(statement_preview hides the unquoted password after identified by, case ignored)
  procedure preview_redacts_identified_by_unquoted;

  --%test(statement_preview hides the value after password, pwd, secret or token followed by =>)
  procedure preview_redacts_named_argument;

  --%test(statement_preview hides the value after password, pwd, secret or token followed by =)
  procedure preview_redacts_assignment;

  --%test(statement_preview of a statement without credentials is unchanged)
  procedure preview_without_credentials_unchanged;

  ----
  --%test(compile_schema with a valid enable-warnings value compiles with these warnings, then restores the session's warning setting)
  --%aftertest(restore_warning_setting)
  procedure compile_schema_applies_and_restores_warnings;

  --%test(compile_schema with a valid enable-warnings value changes only the warning setting of a recompiled object, its PLSQL_CCFLAGS stay)
  --%aftertest(restore_warning_setting)
  procedure compile_schema_with_warnings_keeps_other_settings;

  --%test(compile_schema with an invalid enable-warnings value (a whole ALTER SESSION statement, an injected statement) gives 400 and compiles nothing)
  --%aftertest(restore_warning_setting)
  procedure compile_schema_rejects_invalid_warnings_value;

  --%test(compile_schema restores the session's warning setting when the compile raises an error)
  --%aftertest(restore_warning_setting)
  procedure compile_schema_restores_warnings_on_error;

  --%test(compile_schema without an enable-warnings value leaves the warning setting as it is)
  --%aftertest(restore_warning_setting)
  procedure compile_schema_without_warnings_value_changes_nothing;

  --%test(compile_schema with a value that matches the format but that dbms_warning refuses (ENABLE:99999999) gives 400, compiles nothing and leaves the setting as it is)
  --%aftertest(restore_warning_setting)
  procedure compile_schema_rejects_value_dbms_warning_refuses;

  procedure restore_warning_setting;

  ----
  --%test(runs json fixtures)
  procedure run_all;

  --%test(keep multiline comment slash in place)
  procedure test_multiline_comment_slashs;
end;
/

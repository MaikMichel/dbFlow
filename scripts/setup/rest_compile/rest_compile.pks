create or replace package rest_compile is
    type r_statement is record (
        stmt_type      varchar2(30),
        stmt_text      clob,
        -- INCOMPLETE and BLOCK_OVERRUN only: the file whose end the statement
        -- was open at, from the file-end marker; null otherwise
        file_name      varchar2(4000),
        -- INCOMPLETE, BLOCK_OVERRUN and a block that took in code: the line
        -- that ended the buffer, '/' or '.'; null at the end of the payload
        -- or at a file-end marker
        ended_by       varchar2(1),
        -- an anonymous block that took in code after its END; (BLOCK_OVERRUN,
        -- or ended by '/'): the first lines of code it took in, ' | ' joined
        took_in        varchar2(4000)
    );

    type t_array is table of varchar2(32767) index by binary_integer;
    type t_statement_list is table of r_statement index by binary_integer;
    type t_file_list is table of varchar2(32767) index by binary_integer;

    -- stmt_type of a statement split_into_statements found unterminated at the
    -- end of the script. run_content reports it as a WARNING and does not run it.
    -- A '.' line on its own also ends the buffer without running it, as in
    -- SQL*Plus; the statement is then INCOMPLETE with ended_by '.'.
    c_stmt_incomplete constant varchar2(30) := 'INCOMPLETE';

    -- stmt_type of an anonymous PL/SQL block without a '/' line that took in
    -- further code after its outermost END; (the SQL*Plus buffer keeps
    -- taking in lines up to the next '/' line) and whose buffer was ended
    -- by the end of the payload, a file-end marker or a '.' line.
    -- run_content does not run it, logs an ERROR and stops the run
    -- (success:false, #103, docs/adr/0004). The stmt_text is the block up to
    -- the line of its END;. Ended by a '/' line, such a block keeps its type
    -- and whole buffer and runs, with ended_by and took_in set: if it fails,
    -- the ERROR is logged as BLOCK_OVERRUN with what it took in.
    -- Also the statement_type of those ERROR log entries.
    c_stmt_block_overrun constant varchar2(30) := 'BLOCK_OVERRUN';

    -- stmt_type of an anonymous PL/SQL block (DECLARE/BEGIN/<<label>>) and of
    -- an exec/execute line
    c_stmt_plsql constant varchar2(30) := 'PLSQL';

    -- File-end marker (#102). apply.sh expands the @/@@ includes of a file
    -- into one payload and writes, on a line of its own after the text of
    -- every file (included ones and the master file),
    --   -- dbflow:end-of-file <file>
    -- with <file> relative to the project root. split_into_statements ends the
    -- file there, as SQL*Plus ends each script: a statement still open
    -- (also inside a comment or string) becomes INCOMPLETE with file_name
    -- <file>, and the next file starts with an empty buffer. run_content
    -- reports it as a WARNING whose log entry carries file_name <file>, which
    -- apply.sh prints as the problem's file (an older apply.sh ignores the
    -- field and names the file sent). The marker is
    -- never part of a statement. Only a line that starts with the marker in
    -- column 1, followed by a blank, counts. It is a SQL line comment, so an
    -- older rest_compile ignores it, and a payload without markers (older
    -- apply.sh, dbFlux) is split as before.
    c_file_end_marker constant varchar2(30) := '-- dbflow:end-of-file';


    function run_payload(p_request_name in varchar2,
                         p_payload      in blob,
                         p_content_type in varchar2) return json_object_t;
    procedure run_payload_rest(p_request_name in varchar2,
                               p_payload      in blob,
                               p_content_type in varchar2);
    procedure run_content_rest(p_fname          in varchar2,
                               p_script_content in clob);

    function normalize_input(p_script in clob) return clob;
    function clob_to_lines(p_clob in clob) return t_array;
    function is_sqlplus_command(p_line in varchar2) return boolean;
    procedure clob_append_line(p_target in out nocopy clob, p_line in varchar2);

    function split_into_statements(p_script in clob)
        return t_statement_list;


    -- function split_script(p_script in clob) return t_statement_list;
    -- function classify_statement(p_text in clob) return varchar2;
    procedure execute_statement(p_fname in varchar2,
                                p_stmt in r_statement);
    function run_content(p_fname          in varchar2,
                         p_script_content in clob) return json_object_t;

    -- impapp (#131): an application is always imported into the module's
    -- own schema (the owner of rest_compile) and the APEX workspace that
    -- schema belongs to. A requested target is optional; when it is given and
    -- differs (case-insensitive), the answer is a rejection
    -- {success:false, error:'Bad Request', status:400, message naming the
    -- expected value} and nothing is imported.
    -- import_target resolves the target: {workspace, schema} or the 400 answer.
    function import_target(p_to_workspace in varchar2,
                           p_to_schema    in varchar2) return json_object_t;
    function import_app(p_app_file_content in clob,
                        p_to_workspace     in varchar2,
                        p_to_schema        in varchar2,
                        p_application_id   in number) return json_object_t;

    procedure import_app_rest( p_app_file_content   in clob,
                                p_to_workspace       in varchar2,
                                p_to_schema          in varchar2,
                                p_application_id     in number);

    -- Client token (docs/adr/0001): a random secret, generated at install.
    -- Only its SHA-256 hash is kept, as the constant c_client_token_hash of
    -- the generated package spec rest_compile_config. Every _rest endpoint
    -- compares the hash of the x-dbflow-token request header against it and
    -- answers 401 when they differ, when the header is missing, and when
    -- rest_compile_config is missing or invalid.
    function check_client_token return boolean;

    -- Creates rest_compile_config with a new random client token and prints
    -- the token once, as REST_CLIENT_TOKEN="..." (dbms_output). The old token
    -- stops working. Call it from SQL only: over REST it raises an error.
    procedure rotate_client_token;

    -- Called by the installer: keeps an existing rest_compile_config and
    -- prints a line that the token is unchanged, or else creates one and
    -- prints the new token as REST_CLIENT_TOKEN="..." (dbms_output).
    procedure install_client_token;

    -- Set the client token for the current request. Each ORDS handler binds the
    -- x-dbflow-token request header to a parameter and passes it here, because an
    -- undeclared custom header is not exposed via owa_util.get_cgi_env.
    -- p_client: the ORDS :current_user (the OAuth client_id; null in
    -- token-only mode). The mutating endpoints log the client's name in
    -- rest_compile_logs (#132).
    procedure set_request_token(p_token  in varchar2,
                                p_client in varchar2 default null);

    -- API level: the contract with clients, reported by GET /compile
    -- (docs/adr/0005, "Client contract" in readme.md). It only ever goes up.
    -- Each client (dbFlow's apply.sh, dbFlux) states the minimum it needs and
    -- accepts any higher level; a breaking change raises that minimum.
    -- Level 3: header parameters are also accepted in hyphen form (app-id,
    -- file-name, ...) because proxies like Akamai or nginx drop request
    -- headers whose names contain underscores.
    -- Level 4 (dbFlow 4.0.0, the minimum of dbFlow 4.0.0): the security fixes
    -- of #51: the client token in both modes, the value-only enable-warnings
    -- header (compile_schema, #130), impapp only into the module's own
    -- workspace and schema (#131).
    -- c_version is informational: the dbFlow release that last changed
    -- rest_compile. apply.sh compares it between the project's copy of the
    -- install script and the submodule's.
    c_version   constant varchar2(20) := '4.0.0';
    c_api_level constant pls_integer  := 4;

    function get_version return varchar2;
    function get_api_level return number;
    procedure get_info_rest;

    -- schema compilation (response: JSON with errors in user_errors shape).
    -- p_enable_warnings is a dbms_warning setting string without quotes, e.g.
    -- ENABLE:ALL,DISABLE:(5050,6009); it applies to this compile only, the
    -- session's setting is restored afterwards, on errors too. Empty: the
    -- setting stays as it is. Any other value, and a value dbms_warning
    -- refuses: a rejection {success:false, error:'Bad Request', status:400,
    -- message}, nothing is compiled. Only a rejection carries status; every
    -- other answer, an error response with success false too, is HTTP 200.
    function compile_schema(p_compile_all      in varchar2,
                            p_db_folder        in varchar2,
                            p_enable_warnings  in varchar2,
                            p_warning_string   in varchar2,
                            p_warning_excludes in varchar2) return json_object_t;

    procedure compile_schema_rest(p_compile_all      in varchar2,
                                  p_db_folder        in varchar2,
                                  p_enable_warnings  in varchar2,
                                  p_warning_string   in varchar2,
                                  p_warning_excludes in varchar2);

    -- exports: respond with application/zip on success, error JSON otherwise
    procedure export_app_rest         (p_app_id in varchar2, p_export_options in varchar2);
    procedure export_plugin_rest      (p_app_id in varchar2, p_plugin_name in varchar2);
    procedure export_static_files_rest(p_app_id in varchar2, p_file_name in varchar2);
    procedure export_plugin_files_rest(p_app_id in varchar2, p_plugin_name in varchar2, p_file_name in varchar2);
    procedure export_schema_rest      (p_folder in varchar2, p_file_name in varchar2, p_grants_with_object in varchar2);
    procedure export_rest_module_rest (p_module_name in varchar2);

    -- remove an APEX static file (response: JSON {success, found, removed[]})
    procedure remove_static_file_rest (p_app_id in varchar2, p_file_name in varchar2, p_file_ext in varchar2);
end;
/

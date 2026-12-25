-- Auto-generated install script
-- Source definition: install.def

set define off
set serveroutput on size unlimited
set linesize 1000


prompt >> Executing rest_compile_logs.sql
-- =====================================================================
-- Begin File: rest_compile_logs.sql
-- =====================================================================
-- One row per call of a mutating endpoint (compile, compileschema, impapp,
-- rmstaticfile), rejected calls included (#132). Metadata only: no column
-- holds the script content or the payload.
-- An upgrade (re-running the installer) clears the log on purpose (#49): drop
-- the table when it exists, the same on 19c, 21c and 23ai (#75)
begin
    execute immediate 'drop table rest_compile_logs purge';
exception
    when others then
        -- ORA-00942: table or view does not exist
        if sqlcode != -942 then
            raise;
        end if;
end;
/
create table rest_compile_logs (
    rcl_id             number generated always as identity primary key,
    rcl_time           timestamp with time zone default systimestamp not null,
    rcl_endpoint       varchar2(30 char)   not null,
    rcl_file_name      varchar2(4000 char),
    rcl_payload_size   number,
    rcl_payload_sha256 varchar2(64 char),
    rcl_result         varchar2(10 char)   not null
                       constraint rest_compile_logs_result_ck check (rcl_result in ('SUCCESS', 'ERROR')),
    rcl_http_status    number(3)           not null,
    rcl_client         varchar2(255 char),
    rcl_remote_ip      varchar2(255 char)
);

-- =====================================================================
-- End File: rest_compile_logs.sql
-- =====================================================================


prompt >> Executing rest_compile.pks
-- =====================================================================
-- Begin File: rest_compile.pks
-- =====================================================================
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

-- =====================================================================
-- End File: rest_compile.pks
-- =====================================================================


prompt >> Executing rest_compile.pkb
-- =====================================================================
-- Begin File: rest_compile.pkb
-- =====================================================================
create or replace package body rest_compile is


    g_logs        t_array;
    g_log_entries json_array_t := json_array_t();

    -- warnings of the current run: statements created with compilation errors
    -- and a statement left unterminated at the end of the script (not run)
    g_warning_count pls_integer := 0;

    -- ORA-24344: success with compilation error. SQL*Plus treats it as a
    -- warning, and so does rest_compile (docs/adr/0004).
    e_compiled_with_errors exception;
    pragma exception_init(e_compiled_with_errors, -24344);

    -- client security token of the current request, set by each ORDS handler
    -- from the bound x-dbflow-token header (see set_request_token)
    -- any length a header may have: a longer token is a wrong one (401), not an error
    g_request_token varchar2(32767);
    -- true once an ORDS handler has called set_request_token in this session:
    -- rotate_client_token and install_client_token refuse to run then
    g_rest_request  boolean := false;
    -- request log (#132): ORDS :current_user of the current request and the
    -- HTTP status its response was given (see set_http_status)
    g_request_client varchar2(255 char);
    g_http_status    pls_integer := 200;

    -- state for the schema DDL export helpers (see export_schema_rest)
    c_exp_crlf          constant varchar2(10) := chr(13)||chr(10);
    g_exp_objects_found boolean := false;
    g_exp_files         t_array;

    -- enable-warnings carries a dbms_warning setting string, e.g.
    -- ENABLE:ALL,DISABLE:(5050,6009): entries of
    -- (ENABLE|DISABLE|ERROR):(ALL|SEVERE|PERFORMANCE|INFORMATIONAL|<number>|(<number>,...)),
    -- comma separated, case ignored (#130)
    c_warning_entry constant varchar2(200) :=
        '(ENABLE|DISABLE|ERROR):(ALL|SEVERE|PERFORMANCE|INFORMATIONAL|[0-9]+|\([0-9]+(,[0-9]+)*\))';
    c_warning_format constant varchar2(200) :=
        'a dbms_warning setting without quotes, e.g. ENABLE:ALL,DISABLE:(5050,6009)';

    -- a PL/SQL object of the schema, as user_objects names it (#130)
    type t_plsql_object is record (
        object_type user_objects.object_type%type,
        object_name user_objects.object_name%type
    );
    type t_plsql_objects is table of t_plsql_object;

    /*
    * ANSI color codes for optional debug output.
    *
    * Note:
    * - Debug helper procedures are intentionally kept for ad-hoc troubleshooting.
    * - Not every color constant is used in the current runtime path.
    */
    gc_red           varchar2(7) := chr(27) || '[31m';
    gc_green         varchar2(7) := chr(27) || '[32m';
    gc_yellow        varchar2(7) := chr(27) || '[33m';
    gc_blue          varchar2(7) := chr(27) || '[34m';
    gc_cyan          varchar2(7) := chr(27) || '[36m';
    gc_reset         varchar2(7) := chr(27) || '[0m';

    /*
    * Reset and clear internal logs.
    */
    procedure reset_logs is
    begin
        g_logs.delete;
        g_log_entries := json_array_t();
        g_warning_count := 0;
    end reset_logs;

    procedure set_request_token(p_token  in varchar2,
                                p_client in varchar2 default null) is
    begin
        g_rest_request   := true;
        g_request_token  := lower(trim(p_token));
        g_request_client := substr(p_client, 1, 255);
        g_http_status    := 200;
    end set_request_token;

    /*
    * Set the HTTP status of the response. Use this instead of
    * owa_util.status_line, so that rest_compile_logs records the status.
    */
    procedure set_http_status(p_status in pls_integer,
                              p_reason in varchar2) is
    begin
        g_http_status := p_status;
        owa_util.status_line(p_status, p_reason, false);
    end set_http_status;

    -- defined below
    procedure emit_json_header;
    procedure emit_json_error_response;
    procedure emit_json_response(p_response in json_object_t);

    function reason_phrase(p_status in pls_integer) return varchar2 is
    begin
        return case p_status
                   when 400 then 'Bad Request'
                   when 401 then 'Unauthorized'
                   else 'Error'
               end;
    end reason_phrase;

    /*
    * The one shape of a rejected request (400, 401): nothing was run.
    * {success:false, error:<reason phrase>, status:<HTTP status>, message}
    * Errors while running a script or a compile are not rejections: they are
    * answered with HTTP 200 and build_error_response (docs/adr/0004).
    */
    function rejection(p_status  in pls_integer,
                       p_message in varchar2) return json_object_t is
        l_response json_object_t := json_object_t();
    begin
        l_response.put('success', false);
        l_response.put('error', reason_phrase(p_status));
        l_response.put('status', p_status);
        l_response.put('message', p_message);
        return l_response;
    end rejection;

    -- a response built by rejection: only a rejection carries a status
    function is_rejection(p_response in json_object_t) return boolean is
    begin
        return p_response.has('status');
    end is_rejection;

    -- answer a rejection with its HTTP status (reason phrase to match)
    procedure emit_rejection(p_response in json_object_t) is
        l_status pls_integer := p_response.get_number('status');
    begin
        set_http_status(l_status, reason_phrase(l_status));
        emit_json_header;
        emit_json_response(p_response);
    end emit_rejection;

    function sha256_hex(p_text in varchar2) return varchar2 is
        l_hash varchar2(64);
    begin
        select lower(rawtohex(standard_hash(p_text, 'SHA256')))
          into l_hash
          from dual;
        return l_hash;
    end sha256_hex;

    /*
    * Hash of the client token, from the generated spec rest_compile_config;
    * null when it is missing or invalid.
    *
    * Read dynamically: a static reference would make rest_compile depend on
    * rest_compile_config, and recreating a spec that the running package
    * depends on (rotate_client_token) ends the session with ORA-00600.
    */
    function client_token_hash return varchar2 is
        l_hash varchar2(64);
    begin
        execute immediate 'begin :h := rest_compile_config.c_client_token_hash; end;'
            using out l_hash;
        if regexp_like(l_hash, '^[0-9a-f]{64}$') then
            return l_hash;
        end if;
        return null;
    exception
        when others then
            return null;
    end client_token_hash;

    function check_client_token return boolean is
        l_hash varchar2(64) := client_token_hash;
    begin
        -- create_client_token makes 64 characters; a longer token is wrong,
        -- and is not hashed (SQL takes at most 4000 bytes)
        if l_hash is null or g_request_token is null or length(g_request_token) > 64
           or sha256_hex(g_request_token) <> l_hash then
            emit_rejection(rejection(401, 'Invalid or missing x-dbflow-token header'));
            return false;
        end if;
        return true;
    end check_client_token;

    /*
    * Generate a random client token, (re)create rest_compile_config with its
    * hash and return the plain token. DBMS_CRYPTO is not granted to workspace
    * schemas on hosted APEX, so the token is a hash over several sys_guid()
    * values, dbms_random and the fractional systimestamp (docs/adr/0001).
    */
    function create_client_token return varchar2 is
        l_token varchar2(64);
    begin
        select lower(rawtohex(standard_hash(
                   sys_guid() || sys_guid() || dbms_random.string('X', 32) ||
                   to_char(systimestamp, 'FF9') || sys_guid() || dbms_random.value,
                   'SHA256')))
          into l_token
          from dual;

        execute immediate
               'create or replace package rest_compile_config is' || chr(10)
            || '    -- Generated by rest_compile (install / rotate_client_token), do not edit.' || chr(10)
            || '    -- SHA-256 hash of the client token, see docs/adr/0001.' || chr(10)
            || '    c_client_token_hash constant varchar2(64) := ''' || sha256_hex(l_token) || ''';' || chr(10)
            || 'end rest_compile_config;';

        return l_token;
    end create_client_token;

    procedure rotate_client_token is
        l_token varchar2(64);
    begin
        if g_rest_request then
            raise_application_error(-20010, 'rotate_client_token can only be called from SQL, not over REST');
        end if;
        l_token := create_client_token;
        dbms_output.put_line('# new client token: put it into apply.env, the old token no longer works');
        dbms_output.put_line('REST_CLIENT_TOKEN="' || l_token || '"');
    end rotate_client_token;

    procedure install_client_token is
    begin
        if g_rest_request then
            raise_application_error(-20010, 'install_client_token can only be called from SQL, not over REST');
        end if;
        if client_token_hash is not null then
            dbms_output.put_line('# REST_CLIENT_TOKEN unchanged: keep the value from your apply.env'
                || ' (for a new one run: exec rest_compile.rotate_client_token)');
        else
            dbms_output.put_line('REST_CLIENT_TOKEN="' || create_client_token || '"');
        end if;
    end install_client_token;

    /*
    * Append one line to the in-memory log buffer.
    *
    * This helper is intentionally kept for debug/troubleshooting scenarios.
    */
    procedure log(p_line in varchar2) is
    begin
        g_logs(g_logs.count + 1) := p_line;
    end log;

    /**
    * Print a formatted debug message to DBMS_OUTPUT.
    *
    * This helper is intentionally kept for ad-hoc diagnostics.
    */
    procedure print(p_message    in varchar2,
                    p_color      in varchar2    default null,
                    p0           in varchar2    default null,
                    p1           in varchar2    default null,
                    p2           in varchar2    default null,
                    p3           in varchar2    default null,
                    p4           in varchar2    default null,
                    p5           in varchar2    default null,
                    p6           in varchar2    default null,
                    p7           in varchar2    default null,
                    p8           in varchar2    default null,
                    p9           in varchar2    default null) is

        l_message varchar2(32767);
    begin
      l_message := apex_string.format(p_message, p0, p1, p2, p3, p4, p5, p6, p7, p8, p9);
      dbms_output.put_line(case when p_color is not null then p_color end
                             || l_message ||
                             case when p_color is not null then gc_reset end);
    end;

    procedure debug(p_message    in varchar2,
                    p0           in varchar2    default null,
                    p1           in varchar2    default null,
                    p2           in varchar2    default null,
                    p3           in varchar2    default null,
                    p4           in varchar2    default null,
                    p5           in varchar2    default null,
                    p6           in varchar2    default null,
                    p7           in varchar2    default null,
                    p8           in varchar2    default null,
                    p9           in varchar2    default null) is
    begin
      print(p_message, gc_cyan, p0, p1, p2, p3, p4, p5, p6, p7, p8, p9);
    end;

    function to_json_array_t(p_string in clob) return json_array_t is
        l_array    json_array_t := json_array_t();
        l_line     varchar2(4000 char);
        l_pos      number := 1;
        l_next_pos number;
    begin
        loop
            l_next_pos := instr(p_string, chr(10), l_pos);
            if l_next_pos = 0 then
                l_line := trim(substr(p_string, l_pos));
                if length(l_line) > 0 then
                    l_array.append(l_line);
                end if;
                exit;
            else
                l_line := trim(substr(p_string, l_pos, l_next_pos - l_pos));
                if length(l_line) > 0 then
                    l_array.append(l_line);
                end if;
                l_pos := l_next_pos + 1;
            end if;
        end loop;
        return l_array;
    end to_json_array_t;

    -- statement_preview without credentials (#133): replaces with ***, case
    -- ignored, the word after IDENTIFIED BY and the value after password,
    -- pwd, secret or token followed by = or =>, quoted or not. Matches
    -- inside longer names too (p_password =>, client_secret =): too much
    -- hidden is fine, too little is not.
    function redact_credentials(p_text in clob) return clob is
        l_text clob;
    begin
        l_text := regexp_replace(p_text,
                                 '(identified[[:space:]]+by[[:space:]]+)("[^"]*"|''[^'']*''|[^[:space:];]+)',
                                 '\1***', 1, 0, 'i');
        l_text := regexp_replace(l_text,
                                 '((password|pwd|secret|token)[[:space:]]*=>?[[:space:]]*)("[^"]*"|''[^'']*''|[^[:space:],;)]+)',
                                 '\1***', 1, 0, 'i');
        return l_text;
    end redact_credentials;

    function get_user_errors(p_file_name in varchar2) return json_array_t is
        l_finding json_object_t := json_object_t(); 
        l_return  json_array_t  := json_array_t;
        l_extension varchar2(100 char);
        l_base_file varchar2(1000 char);
    begin
        l_extension := regexp_substr(p_file_name, '[^.]+$');
        l_base_file := regexp_substr(p_file_name, '[^/\\]+$');
        for cur in (with errms as (select attribute, line||':'||position lpos, name, type,
                                            replace(substr(text, 1, instr(text, ':', 1, 1) -1), ' ') errtype,
                                            replace(substr(text, instr(text, ': ', 1, 1) + 2), chr(10), ' ') errtext
                                    from user_errors
                                    where attribute in ('ERROR', 'WARNING')
                                        and lower(name||decode(type, 'PACKAGE', '.pks',
                                                    'PACKAGE BODY', '.pkb',
                                                    'TYPE', '.tps',
                                                    'TYPE BODY', '.tpb',
                                                    '.'||l_extension)) = lower(l_base_file))
                        select attribute, lpos, name, errtype, errtext, max(length(errtype)) over () mlen, max(length(lpos)) over () mlpos
                            from errms
                    order by type, name, lpos)
        loop            
            l_finding.put('attribute', cur.attribute);
            l_finding.put('typeid',    rpad(cur.errtype, cur.mlen, ' '));
            l_finding.put('fileinfo',  p_file_name|| ':' || rpad(cur.lpos, cur.mlpos , ' '));
            l_finding.put('errtext',   cur.errtext);            
            l_return.append(l_finding);
        end loop;

        return l_return;        
    end;
    procedure log_result(p_type        in varchar2,
                         p_status      in varchar2,
                         p_msg         in varchar2,
                         p_stmt        in clob,
                         p_user_errors in json_array_t default null,
                         p_duration_ms in number,
                         p_file_name   in varchar2 default null) is
        l_entry json_object_t := json_object_t();
    begin

        l_entry.put('statement_type', p_type);
        l_entry.put('status', p_status);
        l_entry.put('error_message', p_msg);
        l_entry.put('duration_ms', p_duration_ms);

        -- the @/@@ included file the entry belongs to (#102), when it is
        -- not the file sent; apply.sh prints it as the problem's file
        if p_file_name is not null then
            l_entry.put('file_name', p_file_name);
        end if;

        if p_stmt is not null then
            l_entry.put('statement_preview', to_json_array_t(redact_credentials(p_stmt)));
        end if;
        if p_user_errors is not null then
            l_entry.put('user_errors', p_user_errors);
        end if;
        g_log_entries.append(l_entry);
    end log_result;

    procedure append_runtime_logs(p_response in out nocopy json_object_t) is
        l_logs json_array_t := json_array_t();
    begin
        if g_logs.count > 0 then
            for i in g_logs.first .. g_logs.last loop
                l_logs.append(g_logs(i));
            end loop;
            p_response.put('logs', l_logs);
        end if;

        p_response.put('log_results', g_log_entries);
    end append_runtime_logs;

    procedure emit_json_response(p_response in json_object_t) is
        l_clob clob := p_response.to_clob;
        l_pos  pls_integer := 1;
    begin
        while l_pos <= dbms_lob.getlength(l_clob) loop
            sys.htp.prn(dbms_lob.substr(l_clob, 32767, l_pos));
            l_pos := l_pos + 32767;
        end loop;
    end emit_json_response;

    function build_error_response return json_object_t is
        l_response json_object_t := json_object_t();
    begin
        l_response.put('success', false);
        l_response.put('error', true);
        l_response.put('code', sqlcode);
        l_response.put('message', sqlerrm);
        l_response.put('stackTrace', to_json_array_t(dbms_utility.format_error_backtrace));
        l_response.put('timestamp', current_timestamp);
        append_runtime_logs(l_response);
        return l_response;
    end build_error_response;

    function blob_to_clob_utf8(p_blob in blob) return clob is
        l_clob         clob;
        l_dest_offset  integer := 1;
        l_src_offset   integer := 1;
        l_lang_context integer := dbms_lob.default_lang_ctx;
        l_warning      integer;
    begin
        if p_blob is null or dbms_lob.getlength(p_blob) = 0 then
            return empty_clob();
        end if;

        dbms_lob.createtemporary(l_clob, true);
        dbms_lob.converttoclob(dest_lob     => l_clob,
                               src_blob     => p_blob,
                               amount       => dbms_lob.lobmaxsize,
                               dest_offset  => l_dest_offset,
                               src_offset   => l_src_offset,
                               blob_csid    => nls_charset_id('AL32UTF8'),
                               lang_context => l_lang_context,
                               warning      => l_warning);

        if l_warning != dbms_lob.no_warning then
            raise_application_error(-20001, 'Payload could not be converted from UTF-8.');
        end if;

        return l_clob;
    end blob_to_clob_utf8;

    function is_zip_payload(p_payload      in blob,
                            p_content_type in varchar2) return boolean is
        l_content_type varchar2(255 char) := lower(nvl(trim(p_content_type), ''));
        l_magic        raw(2);
    begin
        if l_content_type like '%zip%' then
            return true;
        end if;

        if p_payload is null or dbms_lob.getlength(p_payload) < 2 then
            return false;
        end if;

        l_magic := dbms_lob.substr(p_payload, 2, 1);
        return l_magic = hextoraw('504B');
    end is_zip_payload;

    procedure extract_single_file_from_zip(p_zip_blob         in blob,
                                           p_request_name     in varchar2,
                                           p_out_file_name    out varchar2,
                                           p_out_file_content out clob) is
        l_files        apex_zip.t_files;
        l_file_name    varchar2(32767);
        l_file_count   pls_integer := 0;
        l_file_content blob;
    begin
        l_files := apex_zip.get_files(p_zipped_blob => p_zip_blob);

        for i in 1 .. l_files.count loop
            if l_files(i) is not null and not regexp_like(l_files(i), '/$') then
                l_file_count := l_file_count + 1;
                l_file_name := l_files(i);
            end if;
        end loop;

        if l_file_count = 0 then
            raise_application_error(-20002, 'ZIP payload does not contain a file.');
        end if;

        if l_file_count > 1 then
            raise_application_error(-20003, 'ZIP payload must contain exactly one file.');
        end if;

        l_file_content := apex_zip.get_file_content(p_zipped_blob => p_zip_blob,
                                                    p_file_name   => l_file_name);

        p_out_file_name := coalesce(l_file_name, p_request_name);
        p_out_file_content := blob_to_clob_utf8(l_file_content);
    end extract_single_file_from_zip;

    /*
    * SHA-256 of a BLOB in plain PL/SQL, as lower-case hex. Fallback of
    * payload_sha256 where DBMS_CRYPTO is not granted (hosted APEX,
    * docs/adr/0001); STANDARD_HASH does not take LOBs. 32-bit words are kept
    * as NUMBER in 0 .. 2^32-1: xor is a + b - 2 * bitand(a, b).
    */
    function sha256_blob_plsql(p_payload in blob) return varchar2 is
        type t_words is table of number index by pls_integer;
        c_mod   constant number := 4294967296;
        c_ones  constant number := 4294967295;
        c_k_hex constant varchar2(512) :=
               '428a2f9871374491b5c0fbcfe9b5dba53956c25b59f111f1923f82a4ab1c5ed5'
            || 'd807aa9812835b01243185be550c7dc372be5d7480deb1fe9bdc06a7c19bf174'
            || 'e49b69c1efbe47860fc19dc6240ca1cc2de92c6f4a7484aa5cb0a9dc76f988da'
            || '983e5152a831c66db00327c8bf597fc7c6e00bf3d5a7914706ca635114292967'
            || '27b70a852e1b21384d2c6dfc53380d13650a7354766a0abb81c2c92e92722c85'
            || 'a2bfe8a1a81a664bc24b8b70c76c51a3d192e819d6990624f40e3585106aa070'
            || '19a4c1161e376c082748774c34b0bcb5391c0cb34ed8aa4a5b9cca4f682e6ff3'
            || '748f82ee78a5636f84c878148cc7020890befffaa4506cebbef9a3f7c67178f2';
        c_h_hex constant varchar2(64) :=
               '6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19';
        -- bytes read per chunk: 255 blocks of 64, whose hex fits a varchar2
        c_chunk constant pls_integer := 16320;
        l_k      t_words;
        l_h      t_words;
        l_pow    t_words;
        l_len    number := nvl(dbms_lob.getlength(p_payload), 0);
        l_full   number := trunc(l_len / 64);
        l_offset number := 1;
        l_amount integer;
        l_chunk  raw(32767);
        l_hex    varchar2(32767);
        l_result varchar2(64);

        function word(p_hex in varchar2, p_index in pls_integer) return number is
        begin
            return to_number(substr(p_hex, p_index * 8 + 1, 8), 'XXXXXXXX');
        end word;

        function bxor(a in number, b in number) return number is
        begin
            return a + b - 2 * bitand(a, b);
        end bxor;

        function rotr(x in number, n in pls_integer) return number is
        begin
            return trunc(x / l_pow(n)) + mod(x, l_pow(n)) * l_pow(32 - n);
        end rotr;

        function shr(x in number, n in pls_integer) return number is
        begin
            return trunc(x / l_pow(n));
        end shr;

        -- one 64-byte block, given as 128 hex characters
        procedure sha256_compress_block(p_block_hex in varchar2) is
            w  t_words;
            a  number := l_h(0);
            b  number := l_h(1);
            c  number := l_h(2);
            d  number := l_h(3);
            e  number := l_h(4);
            f  number := l_h(5);
            g  number := l_h(6);
            hh number := l_h(7);
            s0 number;
            s1 number;
            t1 number;
            t2 number;
        begin
            for i in 0 .. 15 loop
                w(i) := word(p_block_hex, i);
            end loop;
            for i in 16 .. 63 loop
                s0 := bxor(bxor(rotr(w(i - 15), 7), rotr(w(i - 15), 18)), shr(w(i - 15), 3));
                s1 := bxor(bxor(rotr(w(i - 2), 17), rotr(w(i - 2), 19)), shr(w(i - 2), 10));
                w(i) := mod(w(i - 16) + s0 + w(i - 7) + s1, c_mod);
            end loop;

            for i in 0 .. 63 loop
                s1 := bxor(bxor(rotr(e, 6), rotr(e, 11)), rotr(e, 25));
                t1 := mod(hh + s1 + bxor(bitand(e, f), bitand(c_ones - e, g)) + l_k(i) + w(i), c_mod);
                s0 := bxor(bxor(rotr(a, 2), rotr(a, 13)), rotr(a, 22));
                t2 := mod(s0 + bxor(bxor(bitand(a, b), bitand(a, c)), bitand(b, c)), c_mod);
                hh := g;
                g  := f;
                f  := e;
                e  := mod(d + t1, c_mod);
                d  := c;
                c  := b;
                b  := a;
                a  := mod(t1 + t2, c_mod);
            end loop;

            l_h(0) := mod(l_h(0) + a, c_mod);
            l_h(1) := mod(l_h(1) + b, c_mod);
            l_h(2) := mod(l_h(2) + c, c_mod);
            l_h(3) := mod(l_h(3) + d, c_mod);
            l_h(4) := mod(l_h(4) + e, c_mod);
            l_h(5) := mod(l_h(5) + f, c_mod);
            l_h(6) := mod(l_h(6) + g, c_mod);
            l_h(7) := mod(l_h(7) + hh, c_mod);
        end sha256_compress_block;
    begin
        for i in 0 .. 32 loop
            l_pow(i) := power(2, i);
        end loop;
        for i in 0 .. 63 loop
            l_k(i) := word(c_k_hex, i);
        end loop;
        for i in 0 .. 7 loop
            l_h(i) := word(c_h_hex, i);
        end loop;

        -- the complete blocks, straight from the payload
        while l_offset <= l_full * 64 loop
            l_amount := least(c_chunk, l_full * 64 - l_offset + 1);
            dbms_lob.read(p_payload, l_amount, l_offset, l_chunk);
            l_hex := rawtohex(l_chunk);
            for j in 0 .. l_amount / 64 - 1 loop
                sha256_compress_block(substr(l_hex, j * 128 + 1, 128));
            end loop;
            l_offset := l_offset + l_amount;
        end loop;

        -- the rest, padded: 0x80, zeros, the length in bits as 64-bit integer
        l_hex := null;
        if l_len > l_full * 64 then
            l_hex := rawtohex(dbms_lob.substr(p_payload, l_len - l_full * 64, l_full * 64 + 1));
        end if;
        l_hex := l_hex || '80';
        while mod(length(l_hex), 128) != 112 loop
            l_hex := l_hex || '00';
        end loop;
        l_hex := l_hex || lpad(to_char(l_len * 8, 'FMXXXXXXXXXXXXXXXX'), 16, '0');
        for j in 0 .. length(l_hex) / 128 - 1 loop
            sha256_compress_block(substr(l_hex, j * 128 + 1, 128));
        end loop;

        for i in 0 .. 7 loop
            l_result := l_result || lpad(to_char(l_h(i), 'FMXXXXXXXX'), 8, '0');
        end loop;
        return lower(l_result);
    end sha256_blob_plsql;

    /*
    * SHA-256 of the payload as lower-case hex, null without payload.
    * DBMS_CRYPTO where granted (called dynamically, so the package compiles
    * without the grant), else the plain PL/SQL implementation.
    */
    function payload_sha256(p_payload in blob) return varchar2 is
        l_hash raw(32);
    begin
        if p_payload is null then
            return null;
        end if;
        begin
            -- 4 = dbms_crypto.hash_sh256
            execute immediate 'begin :h := sys.dbms_crypto.hash(:p, 4); end;'
                using out l_hash, in p_payload;
            return lower(rawtohex(l_hash));
        exception
            when others then
                return sha256_blob_plsql(p_payload);
        end;
    end payload_sha256;

    /*
    * Request log (#132): one row in rest_compile_logs per call of a mutating
    * endpoint, rejected calls included. Metadata only, never the script
    * content or the payload: its size and SHA-256. The HTTP status is the
    * one set with set_http_status (200 otherwise). Autonomous, so the row
    * survives a rollback or a failing request. A failure to log does not
    * fail the request.
    */
    procedure log_request(p_endpoint  in varchar2,
                          p_file_name in varchar2,
                          p_payload   in blob,
                          p_success   in boolean) is
        pragma autonomous_transaction;
        l_remote_ip varchar2(255 char);
        l_size      number;
        l_sha256    varchar2(64);
        l_result    varchar2(10) := case when p_success then 'SUCCESS' else 'ERROR' end;
        l_status    pls_integer  := g_http_status;
        l_client    varchar2(255 char) := g_request_client;
    begin
        -- computed here, not in the declarations, so their errors reach the
        -- handler below; and not in SQL: a private function can't be called there
        l_size   := dbms_lob.getlength(p_payload);
        l_sha256 := payload_sha256(p_payload);

        -- with OAuth, ORDS gives the client_id as :current_user: log the
        -- client's name, or the value as it came when no client has that id
        if l_client is not null then
            begin
                select name
                  into l_client
                  from user_ords_clients
                 where client_id = g_request_client;
            exception
                when others then
                    l_client := g_request_client;
            end;
        end if;

        begin
            l_remote_ip := substr(owa_util.get_cgi_env('REMOTE_ADDR'), 1, 255);
        exception
            when others then
                l_remote_ip := null;
        end;

        insert into rest_compile_logs (
            rcl_time,
            rcl_endpoint,
            rcl_file_name,
            rcl_payload_size,
            rcl_payload_sha256,
            rcl_result,
            rcl_http_status,
            rcl_client,
            rcl_remote_ip
        ) values (
            systimestamp,
            p_endpoint,
            substr(p_file_name, 1, 4000),
            l_size,
            l_sha256,
            l_result,
            l_status,
            l_client,
            l_remote_ip
        );
        commit;
    exception
        when others then
            rollback;
    end log_request;

    /*
    * Answer a response built by an endpoint (a rejection with its HTTP
    * status, anything else with 200) and log the request with its result.
    */
    procedure emit_and_log_response(p_response  in json_object_t,
                                    p_endpoint  in varchar2,
                                    p_file_name in varchar2,
                                    p_payload   in blob) is
    begin
        if is_rejection(p_response) then
            emit_rejection(p_response);
        else
            emit_json_header;
            emit_json_response(p_response);
        end if;
        log_request(p_endpoint, p_file_name, p_payload,
                    nvl(p_response.get_boolean('success'), false));
    end emit_and_log_response;

    function normalize_input(p_script in clob) return clob is
        l_clean clob := p_script;
    begin
        if l_clean is null then
            return empty_clob();
        end if;

        l_clean := replace(l_clean, chr(13) || chr(10), chr(10));
        l_clean := replace(l_clean, chr(13), chr(10));
        l_clean := rtrim(l_clean, chr(10) || ' ' || chr(9));

        return l_clean || chr(10);
    end normalize_input;

    function clob_to_lines(p_clob in clob)
        return t_array
    is
        l_lines     t_array;
        l_pos       pls_integer := 1;
        l_nl_pos    pls_integer;
        l_len       pls_integer;
        l_line_len  pls_integer;
    begin
        if p_clob is null then
        return l_lines; -- empty associative array
        end if;

        l_len := dbms_lob.getlength(p_clob);

        while l_pos <= l_len loop
            -- Find next LF starting from l_pos
            l_nl_pos := dbms_lob.instr(p_clob, chr(10), l_pos);

            if l_nl_pos = 0 then
                -- Last line without LF at the end
                l_line_len := l_len - l_pos + 1;
            else
                -- Line ends right before LF
                l_line_len := l_nl_pos - l_pos;
            end if;

            if l_line_len > 32767 then
                raise_application_error(
                -20000,
                'Line too long for VARCHAR2(32767): ' || l_line_len || ' characters.'
                );
            end if;

            if l_line_len = 0 then
                l_lines(nvl(l_lines.last, 0) + 1) := '';
            else
                l_lines(nvl(l_lines.last, 0) + 1) := dbms_lob.substr(p_clob, l_line_len, l_pos);
            end if;

            exit when l_nl_pos = 0;  -- no more newlines
            l_pos := l_nl_pos + 1;   -- continue after LF
        end loop;

        return l_lines;
    end clob_to_lines;

    function is_comment_only_line(p_line varchar2) return boolean is
        l_trimmed_line varchar2(32767) := ltrim(p_line);
    begin
        if l_trimmed_line is null then
            return true; -- treat empty as ignorable
        end if;

        if substr(l_trimmed_line, 1, 2) = '--' then
            return true;
        end if;

        return false;
    end;

    function is_sqlplus_command(p_line in varchar2) return boolean is
        l_trimmed_line varchar2(32767) := ltrim(p_line);
        l_upper_line   varchar2(32767);
    begin
        if l_trimmed_line is null then
            return true; -- ignore empty lines
        end if;

        if substr(ltrim(p_line), 1, 2) = '--' then return true; end if;
        l_upper_line := upper(l_trimmed_line);

         -- PROMPT with or without payload
        if regexp_like(l_upper_line, '^PROMPT([[:space:]].*)?$') then
            return true;
        end if;

        -- other directives (keep your existing ones)
        if regexp_like(l_upper_line, '^SET([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^DEFINE([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^UNDEFINE([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^WHENEVER([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^SPOOL([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^(COLUMN|COL)([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^ACCEPT([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^HOST([[:space:]].*)?$') then return true; end if;
        if regexp_like(l_upper_line, '^(REM|REMARK)([[:space:]].*)?$') then return true; end if;

        return false;
    end;

    procedure clob_append_line(p_target in out nocopy clob, p_line in varchar2) is
    begin
        if p_target is null then
        dbms_lob.createtemporary(p_target, true);
        end if;
        dbms_lob.append(p_target, to_clob(p_line || chr(10)));
    end;


    function split_into_statements(p_script in clob) return t_statement_list is
        -- Stateful SQL/PLSQL parser that splits one deployment script into executable
        -- statements while preserving statement text. Terminator handling:
        --   * simple DDL: finalize on ';'
        --   * CREATE [OR REPLACE] of a PL/SQL unit (package [body], procedure,
        --     function, trigger, type [body], library, java, mle module) and of
        --     a view with a WITH FUNCTION/PROCEDURE clause: finalize on slash
        --     line '/'
        --   * any other CREATE [OR REPLACE] (table, view, synonym, mle env, ...):
        --     finalize on ';', like SQL*Plus
        --   * anonymous PL/SQL block (DECLARE/BEGIN/<<label>> ... END;): finalize
        --     on slash line '/', like SQL*Plus. Lines after its END; stay in
        --     the buffer; if any of them is code, the block gets took_in. At
        --     its '/' line it is returned to run as is; open at the end, a
        --     marker or a '.' line it becomes c_stmt_block_overrun, never run
        --   * a statement still open at the end of the script, at a file-end
        --     marker line (c_file_end_marker) or at a '.' line is returned with
        --     stmt_type c_stmt_incomplete; run_content reports it, never runs it
        -- Parsing guards ensure ';' in strings/comments and END IF/LOOP/CASE and
        -- the END of a CASE expression do not prematurely terminate outer blocks.
        l_lines      t_array;
        l_result     t_statement_list;

        -- Current statement buffer
        l_stmt       r_statement;

        -- Stack of expected closing tokens for comments, grouping chars and
        -- simple DDL semicolon-terminated statements.
        type t_stack is table of varchar2(200) index by pls_integer;
        l_stack      t_stack;
        l_stack_top  pls_integer := 0;

        -- States for parsing
        l_in_squote          boolean := false;  -- inside '...'
        l_in_line_comment    boolean := false;  -- inside -- ...
        l_in_block_comment   boolean := false;  -- inside /* ... */
        l_expect_slash_end   boolean := false;  -- PL/SQL unit: requires '/' line to finish
        l_create_kind_pending boolean := false; -- CREATE seen, object kind not read yet
        -- Text of the CREATE statement so far without comments, upper case and
        -- on one line, read by resolve_create_kind. Built line by line while
        -- the kind is pending, so the statement text is not read again.
        l_create_header      varchar2(4000);
        l_create_header_in_comment boolean := false;  -- header line ended inside /* ... */
        l_end_keyword_seen   boolean := false;  -- saw END keyword; close a PL/SQL scope on ';'
        l_plsql_block_depth  pls_integer := 0;  -- active PL/SQL scopes closed by END;
        -- Each PL/SQL scope records whether its own header still needs a BEGIN.
        -- A counter is insufficient because a local subprogram can be declared
        -- inside an outer DECLARE section before the outer BEGIN is reached.
        type t_plsql_scope_stack is table of boolean index by pls_integer;
        l_plsql_scopes      t_plsql_scope_stack;
        l_plsql_scope_top   pls_integer := 0;

        -- Anonymous block (#103): the statement started with DECLARE, BEGIN
        -- or a <<label>>. Once its outermost END; is read, the block is
        -- closed: like the SQL*Plus buffer it still takes in every line up
        -- to the next '/' line, and any code among them (l_took_in) makes it
        -- a c_stmt_block_overrun.
        l_anon_block         boolean := false;
        l_anon_block_closed  boolean := false;
        l_block_end_len      pls_integer;       -- text length up to the END; line
        l_took_in            varchar2(4000);    -- first code lines taken in, ' | ' joined
        l_took_in_count      pls_integer := 0;
        l_took_in_ln         pls_integer;       -- line number last added to l_took_in
        c_took_in_max        constant pls_integer := 3;

        -- Open CASE expressions/statements, each with the l_plsql_scope_top
        -- it was opened in: an END read in that same scope ends the CASE
        -- (expression: END, statement: END CASE), not a PL/SQL block.
        type t_case_stack is table of pls_integer index by pls_integer;
        l_case_scopes        t_case_stack;
        l_case_top           pls_integer := 0;
        l_prev_word          varchar2(30);     -- word read before, END for END CASE

        -- A local PROCEDURE/FUNCTION header was read, its IS/AS not yet; with
        -- the bracket depth (l_stack_top) the header started at, so that an
        -- IS in a parameter default does not count.
        l_subprog_pending    boolean := false;
        l_subprog_stack_top  pls_integer;

        procedure pop_case is
        begin
            if l_case_top > 0 then
                l_case_scopes.delete(l_case_top);
                l_case_top := l_case_top - 1;
            end if;
        end pop_case;

        procedure push(p_token varchar2) is
        begin
            l_stack_top := l_stack_top + 1;
            l_stack(l_stack_top) := p_token;
        end;

        function top return varchar2 is
        begin
            return case when l_stack_top > 0 then l_stack(l_stack_top) end;
        end;

        procedure pop_expected(p_token varchar2) is
        begin
            if l_stack_top > 0 and l_stack(l_stack_top) = p_token then
                l_stack.delete(l_stack_top);
                l_stack_top := l_stack_top - 1;
            end if;
        end;

        -- A statement that turns out to end at ';' gets its SEMICOLON token
        -- below the brackets opened on the lines read before.
        procedure push_bottom(p_token varchar2) is
        begin
            for i in reverse 1 .. l_stack_top loop
                l_stack(i + 1) := l_stack(i);
            end loop;
            l_stack(1) := p_token;
            l_stack_top := l_stack_top + 1;
        end;

        function stack_empty return boolean is
        begin
            return l_stack_top = 0;
        end;

        function only_semicolon_pending return boolean is
        begin
            return l_stack_top = 1 and l_stack(1) = 'SEMICOLON';
        end;

        procedure skip_leading_block_comments(p_line         in out nocopy varchar2,
                                              p_line_skipped out boolean) is
            l_close_pos pls_integer;
            l_work      varchar2(32767) := p_line;
        begin
            p_line_skipped := false;

            loop
                if l_in_block_comment then
                    l_close_pos := instr(l_work, '*/');

                    if l_close_pos = 0 then
                        p_line := null;
                        p_line_skipped := true;
                        return;
                    end if;

                    l_work := ltrim(substr(l_work, l_close_pos + 2));
                    l_in_block_comment := false;

                    if l_work is null then
                        p_line := null;
                        p_line_skipped := true;
                        return;
                    end if;
                elsif regexp_like(ltrim(l_work), '^/\*') then
                    l_work := ltrim(l_work);
                    l_close_pos := instr(l_work, '*/');

                    if l_close_pos = 0 then
                        l_in_block_comment := true;
                        p_line := null;
                        p_line_skipped := true;
                        return;
                    end if;

                    l_work := ltrim(substr(l_work, l_close_pos + 2));

                    if l_work is null then
                        p_line := null;
                        p_line_skipped := true;
                        return;
                    end if;
                else
                    exit;
                end if;
            end loop;

            p_line := l_work;
        end skip_leading_block_comments;

        procedure open_plsql_scope(p_requires_begin in boolean default false) is
        begin
            l_plsql_block_depth := l_plsql_block_depth + 1;
            l_plsql_scope_top := l_plsql_scope_top + 1;
            l_plsql_scopes(l_plsql_scope_top) := p_requires_begin;
        end open_plsql_scope;

        procedure handle_begin_keyword is
        begin
            if l_plsql_scope_top > 0 and l_plsql_scopes(l_plsql_scope_top) then
                l_plsql_scopes(l_plsql_scope_top) := false;
            else
                open_plsql_scope;
            end if;
        end handle_begin_keyword;

        procedure close_plsql_scope is
        begin
            if l_plsql_block_depth > 0 then
                l_plsql_block_depth := l_plsql_block_depth - 1;
            end if;

            if l_plsql_scope_top > 0 then
                l_plsql_scopes.delete(l_plsql_scope_top);
                l_plsql_scope_top := l_plsql_scope_top - 1;
            end if;
        end close_plsql_scope;

        function next_word(p_line varchar2, p_pos pls_integer) return varchar2 is
            l_j pls_integer := p_pos;
            l_len pls_integer := length(p_line);
        begin
            -- skip spaces
            while l_j <= l_len and substr(p_line, l_j, 1) in (' ', chr(9)) loop
                l_j := l_j + 1;
            end loop;

            -- if next is ';' then treat as no word
            if l_j > l_len or substr(p_line, l_j, 1) = ';' then
                return null;
            end if;

            -- read identifier-ish word
            declare
                l_k pls_integer := l_j;
            begin
                while l_k <= l_len and regexp_like(substr(p_line, l_k, 1), '[A-Za-z_0-9$#]') loop
                    l_k := l_k + 1;
                end loop;
                return upper(substr(p_line, l_j, l_k - l_j));
            end;
        end;

        -- A statement whose first code line starts with DECLARE, BEGIN or a
        -- <<label>> is an anonymous block. Like SQL*Plus it runs only at its
        -- slash line, not at the ';' after END: without the slash line it
        -- stays open (#103, docs/adr/0004). Called before the line is added
        -- to the statement text, so an empty text means the first code line.
        procedure require_slash_if_block_start is
        begin
            if dbms_lob.getlength(l_stmt.stmt_text) = 0 then
                l_expect_slash_end := true;
                l_anon_block       := true;
                l_stmt.stmt_type   := c_stmt_plsql;
            end if;
        end require_slash_if_block_start;

        -- Detect openers based on keywords (outside comments/strings)
        procedure handle_keyword_openers(p_line varchar2) is
            -- leading <<label>>s removed: "<<l>> begin" opens a block as "begin"
            c_labels constant varchar2(100) :=
                '^[[:space:]]*(<<[[:space:]]*[A-Z0-9_$#"]+[[:space:]]*>>[[:space:]]*)+';
            l_up varchar2(32767) := upper(p_line);
        begin
            if regexp_like(l_up, c_labels) then
                require_slash_if_block_start;
                l_up := regexp_replace(l_up, c_labels, ' ');
            end if;

            -- a CREATE line inside an anonymous block does not start a statement
            if not l_anon_block and regexp_like(l_up, '^[[:space:]]*CREATE([[:space:]]|$)') then
                -- Treated as a PL/SQL unit until resolve_create_kind has read
                -- the object kind, which may be on a later line.
                l_expect_slash_end         := true;
                l_create_kind_pending      := true;
                l_create_header            := null;
                l_create_header_in_comment := false;
                open_plsql_scope(p_requires_begin => true);
                l_stmt.stmt_type := 'OTHER';

            elsif regexp_like(l_up, '^[[:space:]]*ALTER([[:space:]]|$)') then
                push('SEMICOLON'); -- ends with ;

            elsif regexp_like(l_up, '^[[:space:]]*DECLARE([[:space:]]|$)') then
                require_slash_if_block_start;
                open_plsql_scope(p_requires_begin => true);
                l_stmt.stmt_type := nvl(l_stmt.stmt_type, c_stmt_plsql);

            elsif regexp_like(l_up, '^[[:space:]]*BEGIN([[:space:]]|$)') then
                require_slash_if_block_start;
                -- Header BEGIN for DECLARE/CREATE/local subprogram consumes the
                -- pending header debt. Additional BEGIN starts a nested block.
                handle_begin_keyword;
                l_stmt.stmt_type := nvl(l_stmt.stmt_type, c_stmt_plsql);

            elsif regexp_like(l_up, '^[[:space:]]*(PROCEDURE|FUNCTION)[[:space:]]+[A-Z_0-9$#"]') then
                -- Local subprogram declaration inside DECLARE/BEGIN blocks.
                -- Example:
                --   declare
                --     procedure p is
                --     begin
                --       null;
                --     end;
                --   begin
                --     p;
                --   end;
                --
                -- Without this, END; from local subprograms could close the outer block
                -- too early and split one statement into multiple fragments.
                -- The header's IS/AS (also on a later line) opens the scope; a
                -- ';' first makes it a forward declaration, which opens none.
                if l_plsql_block_depth > 0 then
                    l_subprog_pending   := true;
                    l_subprog_stack_top := l_stack_top;
                end if;
            end if;
        end;

        -- Appends a line to l_create_header without its comments.
        procedure add_create_header_line(p_line in varchar2) is
            l_line varchar2(4000) := substr(p_line, 1, 4000);
            l_code varchar2(4000);
            l_i    pls_integer := 1;
        begin
            while l_i <= nvl(length(l_line), 0) loop
                if l_create_header_in_comment then
                    if substr(l_line, l_i, 2) = '*/' then
                        l_create_header_in_comment := false;
                        l_code := l_code || ' ';
                        l_i := l_i + 2;
                    else
                        l_i := l_i + 1;
                    end if;
                elsif substr(l_line, l_i, 2) = '--' then
                    exit;
                elsif substr(l_line, l_i, 2) = '/*' then
                    l_create_header_in_comment := true;
                    l_code := l_code || ' ';
                    l_i := l_i + 2;
                else
                    l_code := l_code || substr(l_line, l_i, 1);
                    l_i := l_i + 1;
                end if;
            end loop;

            -- one blank between words, blanks around brackets: "AS(" is "AS ("
            l_code := upper(translate(l_code, chr(9) || chr(13), '  '));
            l_code := replace(replace(l_code, '(', ' ( '), ')', ' ) ');
            l_create_header := substr(regexp_replace(l_create_header || ' ' || l_code || ' ',
                                                     ' {2,}', ' '),
                                      1, 4000);
        end add_create_header_line;

        -- Reads the object kind of a CREATE [OR REPLACE] statement from
        -- l_create_header. Only PL/SQL units, and views with a WITH
        -- FUNCTION/PROCEDURE clause, wait for the slash line; everything else
        -- (table, view, synonym, ...) ends at ';' like a simple DDL statement.
        -- Stays pending while the words that decide are not read yet.
        procedure resolve_create_kind is
            -- Words between CREATE and the object kind. The second word of
            -- OR REPLACE, NO FORCE and AND RESOLVE/COMPILE may be on a later line.
            c_prefix constant varchar2(300) :=
                '^ ?CREATE( OR( REPLACE)?)?'
                || '( (EDITIONABLE|NONEDITIONABLE|EDITIONING|FORCE|NOFORCE|NO( FORCE)?|AND( RESOLVE| COMPILE)?))* ';
            l_rest     varchar2(4000);
            l_after_as varchar2(4000);
            l_word1    varchar2(4000);
            l_word2    varchar2(4000);
            l_plsql    boolean := false;
        begin
            -- a header that is full with the kind still open ends at ';'
            if length(l_create_header) < 4000 then
                l_rest  := regexp_replace(l_create_header, c_prefix, ' ');
                l_word1 := regexp_substr(l_rest, '[^ ]+', 1, 1);
                l_word2 := regexp_substr(l_rest, '[^ ]+', 1, 2);

                if l_word1 is null then
                    return;
                elsif l_word1 in ('PROCEDURE', 'FUNCTION', 'TRIGGER', 'LIBRARY', 'JAVA') then
                    l_plsql := true;
                    l_stmt.stmt_type := case when l_word1 in ('PROCEDURE', 'FUNCTION') then l_word1 else 'OTHER' end;
                elsif l_word1 in ('PACKAGE', 'TYPE', 'MLE') then
                    if l_word2 is null then
                        return;  -- PACKAGE or PACKAGE BODY, MLE MODULE or MLE ENV
                    end if;
                    l_plsql := l_word1 != 'MLE' or l_word2 = 'MODULE';
                    l_stmt.stmt_type := case
                                          when l_word1 = 'PACKAGE' and l_word2 = 'BODY' then 'PACKAGE_BODY'
                                          when l_word1 = 'PACKAGE' then 'PACKAGE'
                                          else 'OTHER'
                                        end;
                elsif l_word1 = 'VIEW' then
                    -- SQL*Plus needs the slash line for a WITH plsql_declarations clause
                    if instr(l_rest, ' AS ') = 0 then
                        return;
                    end if;
                    l_after_as := substr(l_rest, instr(l_rest, ' AS ') + 3);
                    l_word1 := regexp_substr(l_after_as, '[^ ]+', 1, 1);
                    l_word2 := regexp_substr(l_after_as, '[^ ]+', 1, 2);

                    if l_word1 is null or (l_word1 = 'WITH' and l_word2 is null) then
                        return;
                    end if;
                    l_plsql := l_word1 = 'WITH' and l_word2 in ('FUNCTION', 'PROCEDURE');
                end if;
            end if;

            l_create_kind_pending := false;

            if not l_plsql then
                -- not a PL/SQL unit: end at ';' like simple DDL
                l_expect_slash_end  := false;
                l_plsql_block_depth := 0;
                l_plsql_scopes.delete;
                l_plsql_scope_top   := 0;
                -- a null stmt_type marks plain SQL: execute_statement strips
                -- its trailing ';' (a PL/SQL unit keeps it)
                l_stmt.stmt_type    := null;
                push_bottom('SEMICOLON');
            end if;
        end resolve_create_kind;

        procedure reset_state is
        begin
            l_stmt := null;
            l_stack.delete;
            l_stack_top := 0;

            l_in_squote           := false;
            l_in_line_comment     := false;
            l_in_block_comment    := false;
            l_expect_slash_end    := false;
            l_create_kind_pending := false;
            l_create_header       := null;
            l_create_header_in_comment := false;
            l_end_keyword_seen    := false;
            l_plsql_block_depth   := 0;
            l_plsql_scopes.delete;
            l_plsql_scope_top    := 0;
            l_anon_block         := false;
            l_anon_block_closed  := false;
            l_block_end_len      := null;
            l_took_in            := null;
            l_took_in_count      := 0;
            l_took_in_ln         := null;
            l_case_scopes.delete;
            l_case_top           := 0;
            l_prev_word          := null;
            l_subprog_pending    := false;
            l_subprog_stack_top  := null;
        end reset_state;

        procedure finalize_statement is
            l_idx pls_integer;
        begin
            if l_stmt.stmt_text is null then
                return;
            end if;

            -- an overrun block: keep its text up to the line of its END; and
            -- the first code lines it took in
            if l_stmt.stmt_type = c_stmt_block_overrun then
                dbms_lob.trim(l_stmt.stmt_text, l_block_end_len);
                l_stmt.took_in := l_took_in;
            end if;

            l_idx := nvl(l_result.last, 0) + 1;
            l_result(l_idx) := l_stmt;

            reset_state;
        end finalize_statement;

        -- Ends the open statement at a line that does not run it: the end of
        -- the payload or a file-end marker (p_ended_by null) or a '.' line.
        -- It becomes c_stmt_incomplete, or c_stmt_block_overrun when it is an
        -- anonymous block that took in code after its END;.
        procedure end_buffer_without_running(p_ended_by  in varchar2,
                                             p_file_name in varchar2) is
        begin
            if l_took_in is not null then
                l_stmt.stmt_type := c_stmt_block_overrun;
            else
                l_stmt.stmt_type := c_stmt_incomplete;
            end if;
            l_stmt.ended_by  := p_ended_by;
            l_stmt.file_name := p_file_name;
            finalize_statement;
        end end_buffer_without_running;

        -- At the slash line. The buffer runs as it is, as in SQL*Plus, also
        -- when it is an anonymous block that took in code after its END;:
        -- that fails to parse, so nothing of it runs, and run_content adds
        -- what was taken in to the error. If it runs fine, the END; was
        -- miscounted and it was no overrun.
        procedure end_buffer_at_slash is
        begin
            if l_took_in is not null then
                l_stmt.ended_by := '/';
                l_stmt.took_in  := l_took_in;
            end if;
            finalize_statement;
        end end_buffer_at_slash;

        -- A file-end marker line: the file ends here, as a script in SQL*Plus.
        -- An open statement is not run; the next file starts from scratch.
        procedure end_file_at_marker(p_file_name in varchar2) is
        begin
            if l_stmt.stmt_text is not null then
                end_buffer_without_running(p_ended_by => null, p_file_name => p_file_name);
            else
                reset_state;  -- e.g. an open block comment before any statement
            end if;
        end end_file_at_marker;

    begin -- split_into_statements
        if p_script is null then
            return l_result;
        end if;

        l_lines := clob_to_lines(p_script);

        for ln in 1 .. l_lines.count loop
            declare
                l_line               varchar2(32767) := l_lines(ln);
                l_upper_trimmed_line varchar2(32767) := upper(ltrim(l_line));
                l_trimmed_line       varchar2(32767) := ltrim(l_line);
                l_i                  pls_integer;
                l_ch                 varchar2(1 char);
                l_next2              varchar2(2 char);
                l_prev               varchar2(1 char);
                l_line_skipped       boolean := false;
                l_first_word         boolean := true;  -- no word read on this line yet
                l_is_slash_line boolean;
                l_is_period_line boolean;
            begin
                -- checked first: ends the file even inside a comment or string
                if substr(l_line, 1, length(c_file_end_marker) + 1) = c_file_end_marker || ' ' then
                    end_file_at_marker(trim(substr(l_line, length(c_file_end_marker) + 2)));
                    continue;
                end if;

                if l_stmt.stmt_text is null then
                    skip_leading_block_comments(p_line => l_line,
                                                p_line_skipped => l_line_skipped);
                    if l_line_skipped then
                        continue;
                    end if;
                end if;

                l_trimmed_line := ltrim(l_line);
                l_upper_trimmed_line := upper(l_trimmed_line);
                l_is_slash_line := regexp_like(l_upper_trimmed_line, '^/[[:space:]]*$');
                l_is_period_line := regexp_like(l_trimmed_line, '^\.[[:space:]]*$');
                l_in_line_comment := false;

                -- SQL*Plus EXEC/EXECUTE: convert to executable anonymous PL/SQL block
                --   exec dbms_session.reset_package
                -- -> begin dbms_session.reset_package; end;
                if l_stmt.stmt_text is null and regexp_like(l_upper_trimmed_line, '^(EXEC|EXECUTE)([[:space:]]|$)') then
                    declare
                        l_exec_call varchar2(32767);
                    begin
                        l_exec_call := regexp_replace(l_trimmed_line,
                                                      '^(EXEC|EXECUTE)[[:space:]]+',
                                                      '',
                                                      1,
                                                      1,
                                                      'i');
                        l_exec_call := rtrim(l_exec_call);

                        if l_exec_call is not null then
                            if substr(l_exec_call, -1) != ';' then
                                l_exec_call := l_exec_call || ';';
                            end if;

                            dbms_lob.createtemporary(l_stmt.stmt_text, true);
                            l_stmt.stmt_type := c_stmt_plsql;
                            clob_append_line(l_stmt.stmt_text, 'begin ' || l_exec_call || ' end;');
                            finalize_statement;
                        end if;
                    end;
                    continue;
                end if;

                -- Ignore SQL*Plus directives (but not "/" because we use it as terminator)
                if l_stmt.stmt_text is null and not l_is_slash_line and is_sqlplus_command(l_line) then
                    continue;
                end if;

                -- Slash lines terminate CREATE OR REPLACE units and simple SQL/DDL
                -- statements that are otherwise only waiting for their SQL*Plus
                -- script terminator.
                if l_is_slash_line and not l_in_squote and not l_in_line_comment and not l_in_block_comment then
                    -- SQL*Plus/SQLcl delimiter: never part of the statement text.
                    -- For simple DDL we only accept slash when no grouping remains
                    -- open and the pending stack entry is the synthetic SEMICOLON token.
                    if l_stmt.stmt_text is not null
                       and ((l_expect_slash_end and stack_empty)
                         or (only_semicolon_pending and l_plsql_block_depth = 0)) then
                        end_buffer_at_slash;
                    end if;
                    continue;
                end if;

                -- SQL*Plus: a '.' line on its own ends the buffer without
                -- running it. It is never part of the statement text.
                if l_is_period_line and not l_in_squote and not l_in_block_comment then
                    if l_stmt.stmt_text is not null then
                        end_buffer_without_running(p_ended_by => '.', p_file_name => null);
                    end if;
                    continue;
                end if;

                -- If we are not currently building a statement, ignore pure comment lines
                if l_stmt.stmt_text is null and is_comment_only_line(l_line) then
                    continue;
                end if;

                -- Start statement buffer if needed
                if l_stmt.stmt_text is null then
                    dbms_lob.createtemporary(l_stmt.stmt_text, true);
                end if;

                -- Only check keyword-openers at line start when not inside string/comment
                -- (none once an anonymous block is closed: the lines it takes
                -- in up to the slash line start no statement of their own)
                if (not l_in_squote) and (not l_in_line_comment) and (not l_in_block_comment)
                   and not l_anon_block_closed then
                    handle_keyword_openers(l_line);
                end if;

                -- Append original line to statement text
                clob_append_line(l_stmt.stmt_text, l_line);

                if l_create_kind_pending then
                    add_create_header_line(l_line);
                    resolve_create_kind;
                end if;

                -- Parse characters to maintain stack and detect completion
                l_i := 1;

                while l_i <= length(l_line) loop
                    l_ch    := substr(l_line, l_i, 1);
                    l_next2 := substr(l_line, l_i, 2);
                    l_prev  := case when l_i > 1 then substr(l_line, l_i - 1, 1) end;

                    -- Line comment start: -- (only when not in string and not in block comment)
                    if (not l_in_squote) and (not l_in_block_comment) and l_next2 = '--' then
                        l_in_line_comment := true;
                        exit;
                    end if;

                    -- Block comment open/close
                    if (not l_in_squote) then
                        if (not l_in_block_comment) and l_next2 = '/*' then
                            l_in_block_comment := true;
                            l_i := l_i + 2;
                            continue;
                        elsif l_in_block_comment and l_next2 = '*/' then
                            l_in_block_comment := false;
                            l_i := l_i + 2;
                            continue;
                        end if;
                    end if;

                    -- If inside block comment, ignore everything else
                    if l_in_block_comment then
                        l_i := l_i + 1;
                        continue;
                    end if;

                    -- code after the END; of an anonymous block: taken in
                    if l_anon_block_closed and l_ch not in (' ', chr(9), chr(13))
                       and (l_took_in_ln is null or l_took_in_ln != ln) then
                        l_took_in_ln := ln;
                        if l_took_in_count < c_took_in_max then
                            l_took_in := substrb(l_took_in
                                                || case when l_took_in_count > 0 then ' | ' end
                                                || trim(translate(l_line, chr(9) || chr(13), '  ')),
                                                1, 4000);
                            l_took_in_count := l_took_in_count + 1;
                        end if;
                    end if;

                    -- String literal handling for '
                    if l_ch = '''' then
                        if l_in_squote then
                            -- handle escaped quote ''
                            if substr(l_line, l_i + 1, 1) = '''' then
                                l_i := l_i + 2;
                                continue;
                            else
                                l_in_squote := false;
                                l_i := l_i + 1;
                                continue;
                            end if;
                        else
                            l_in_squote := true;
                            l_prev_word := null;
                            l_i := l_i + 1;
                            continue;
                        end if;
                    end if;

                    -- If inside string, do not treat tokens/semicolons as terminators
                    if l_in_squote then
                        l_i := l_i + 1;
                        continue;
                    end if;

                    -- A quoted identifier ("Begin", "END") is a name, never a
                    -- keyword: skip it up to its closing quote on this line.
                    if l_ch = '"' then
                        -- a quoted <<label>> is no word, as below
                        if not regexp_like(substr(l_line, 1, l_i - 1), '<<[[:space:]]*$') then
                            l_first_word := false;
                        end if;
                        l_prev_word := null;
                        l_i := instr(l_line, '"', l_i + 1);
                        l_i := case when l_i = 0 then length(l_line) + 1 else l_i + 1 end;
                        continue;
                    end if;

                    -- Bracket/paren openers/closers
                    if l_ch = '(' then
                        push(')');
                    elsif l_ch = '[' then
                        push(']');
                    elsif l_ch = '{' then
                        push('}');
                    elsif l_ch = ')' then
                        pop_expected(')');
                    elsif l_ch = ']' then
                        pop_expected(']');
                    elsif l_ch = '}' then
                        pop_expected('}');
                    end if;

                    -- Detect END keyword (very simplified)
                    -- We only use it to satisfy "DECLARE/BEGIN ends with END;"
                    -- if regexp_like(upper(substr(line, i)), '^END([^[:alnum:]_$#]|$)') then
                    --     l_end_keyword_seen := true;
                    -- end if;
                    -- Detect END keyword (only treat END; / END <label>; as block end, not END IF/LOOP/CASE)
                    if regexp_like(l_ch, '[A-Za-z_]') then
                        declare
                            l_j pls_integer := l_i;
                            l_word varchar2(300);
                            l_word_after varchar2(300);
                        begin
                            while l_j <= length(l_line) and regexp_like(substr(l_line, l_j, 1), '[A-Za-z_0-9$#]') loop
                                l_j := l_j + 1;
                            end loop;

                            l_word := upper(substr(l_line, l_i, l_j - l_i));

                            -- BEGIN/DECLARE later in the line (at its start: handle_keyword_openers),
                            -- only inside a PL/SQL block: in plain SQL a BEGIN is a name
                            -- ("insert into t (id, begin) ...")
                            if not l_first_word and not l_anon_block_closed and l_word = 'BEGIN'
                               and l_plsql_block_depth > 0 then
                                handle_begin_keyword;
                            elsif not l_first_word and not l_anon_block_closed and l_word = 'DECLARE'
                                  and l_plsql_block_depth > 0 then
                                open_plsql_scope(p_requires_begin => true);
                            elsif l_subprog_pending and l_word in ('IS', 'AS')
                                  and l_stack_top = l_subprog_stack_top then
                                -- IS/AS of a local subprogram header
                                open_plsql_scope(p_requires_begin => true);
                                l_subprog_pending := false;
                            elsif l_word = 'CASE' and nvl(l_prev_word, '-') != 'END' then
                                l_case_top := l_case_top + 1;
                                l_case_scopes(l_case_top) := l_plsql_scope_top;
                            elsif l_word = 'END' then
                                l_word_after := next_word(l_line, l_j);  -- word after END

                                if l_word_after = 'CASE' then
                                    pop_case;  -- END CASE of a CASE statement
                                elsif l_case_top > 0 and l_case_scopes(l_case_top) = l_plsql_scope_top then
                                    pop_case;  -- END of a CASE expression, no block end
                                elsif l_word_after is null or l_word_after not in ('IF', 'LOOP') then
                                    l_end_keyword_seen := true;
                                end if;
                            end if;
                            l_prev_word := substr(l_word, 1, 30);
                            -- a <<label>> is no word: "<<l>> begin" starts with BEGIN
                            if not regexp_like(substr(l_line, 1, l_i - 1), '<<[[:space:]]*$') then
                                l_first_word := false;
                            end if;

                            l_i := l_j - 1; -- advance past the word
                        end;
                    elsif l_ch not in (' ', chr(9), chr(13)) then
                        -- only blanks between END and CASE make END CASE:
                        -- "end; case", "end, case", "end || case" are none
                        l_prev_word := null;
                    end if;

                    -- Statement terminator ;
                    if l_ch = ';' then

                        -- ';' before IS/AS: a forward declaration
                        if l_subprog_pending and l_stack_top = l_subprog_stack_top then
                            l_subprog_pending := false;
                        end if;

                        if l_end_keyword_seen and l_plsql_block_depth > 0 then
                            close_plsql_scope;
                            l_end_keyword_seen := false;

                            -- the outermost END; of an anonymous block
                            if l_anon_block and l_plsql_block_depth = 0 and not l_anon_block_closed then
                                l_anon_block_closed := true;
                                l_block_end_len     := dbms_lob.getlength(l_stmt.stmt_text);
                            end if;
                        end if;

                        -- Pop SEMICOLON expectation for simple DDL
                        if top = 'SEMICOLON' then
                            pop_expected('SEMICOLON');
                        end if;

                        -- If everything is closed and we do NOT require slash termination, finalize now
                        if stack_empty and l_plsql_block_depth = 0 and not l_expect_slash_end then
                            finalize_statement;
                        end if;
                    end if;

                    l_i := l_i + 1;
                end loop;

                -- If CREATE OR REPLACE and stack empty, we still wait for "/" line
                if stack_empty and l_expect_slash_end then
                    -- do nothing here; slash line will finalize
                    null;
                end if;

            end;
        end loop;

        -- A statement still open at the end has no terminator. SQL*Plus would
        -- not run it either; return it marked, so that it is reported and
        -- never dropped silently.
        if l_stmt.stmt_text is not null then
            end_buffer_without_running(p_ended_by => null, p_file_name => null);
        end if;

        return l_result;
    end split_into_statements;

    function strip_trailing_sql_terminator(p_stmt_text in clob) return clob is
        l_stmt clob;
        l_len  pls_integer;
        l_ch   varchar2(1 char);
    begin
        if p_stmt_text is null then
            return null;
        end if;

        dbms_lob.createtemporary(l_stmt, true);
        dbms_lob.append(l_stmt, p_stmt_text);

        l_len := dbms_lob.getlength(l_stmt);
        while l_len > 0 loop
            l_ch := dbms_lob.substr(l_stmt, 1, l_len);
            exit when l_ch not in (' ', chr(9), chr(10), chr(13));
            l_len := l_len - 1;
        end loop;

        if l_len < dbms_lob.getlength(l_stmt) then
            dbms_lob.trim(l_stmt, l_len);
        end if;

        if l_len > 0 and dbms_lob.substr(l_stmt, 1, l_len) = ';' then
            dbms_lob.trim(l_stmt, l_len - 1);
        end if;

        return l_stmt;
    end strip_trailing_sql_terminator;

    -- Error message for an anonymous block without '/' that took in code
    -- after its END; (#103, docs/adr/0004)
    function block_overrun_message(p_fname in varchar2,
                                   p_stmt  in r_statement) return varchar2 is
    begin
        return substrb('Anonymous block in '
                       || nvl(p_stmt.file_name, p_fname)
                       || ' has no "/" line after its END; and took in the lines after it up to '
                       || case p_stmt.ended_by
                            when '/' then 'the next "/" line, which ran them as one block'
                            when '.' then 'a "." line, so it was not run'
                            else 'the end of the file, so it was not run'
                          end
                       || '. Add a "/" line after the block. Lines taken in: '
                       || p_stmt.took_in,
                       1, 2000);
    end block_overrun_message;

    procedure execute_statement(p_fname in varchar2,
                                p_stmt in r_statement) is
        l_start     number := dbms_utility.get_time;
        l_stmt_text clob := p_stmt.stmt_text;
    begin
        -- null stmt_type: plain SQL (split_into_statements leaves it null for
        -- statements that end at ';'). PL/SQL units keep their ';'.
        if p_stmt.stmt_type is null then
            l_stmt_text := strip_trailing_sql_terminator(p_stmt.stmt_text);
        end if;

        execute immediate l_stmt_text;
        log_result(p_type => p_stmt.stmt_type,
                   p_status => 'SUCCESS',
                   p_msg => null,
                   p_stmt => null,
                   p_duration_ms => (dbms_utility.get_time - l_start) * 10); 
    exception
        when e_compiled_with_errors then
            -- the object exists but has compile errors: a warning, like in
            -- SQL*Plus. Log the problems and go on with the next statement.
            g_warning_count := g_warning_count + 1;
            log_result(p_type => p_stmt.stmt_type,
                       p_status => 'WARNING',
                       p_msg => sqlerrm,
                       p_stmt => p_stmt.stmt_text,
                       p_user_errors => get_user_errors(p_file_name => p_fname),
                       p_duration_ms => (dbms_utility.get_time - l_start) * 10);
        when others then
            -- an anonymous block that took in code up to its '/' line fails
            -- to parse: say what it took in (#103)
            log_result(p_type => case when p_stmt.took_in is not null
                                      then c_stmt_block_overrun else p_stmt.stmt_type end,
                       p_status => 'ERROR',
                       p_msg => case when p_stmt.took_in is not null
                                     then substrb(block_overrun_message(p_fname, p_stmt) || ' - ' || sqlerrm, 1, 4000)
                                     else sqlerrm end,
                       p_stmt => p_stmt.stmt_text,
                       p_user_errors => get_user_errors(p_file_name => p_fname),
                       p_duration_ms => (dbms_utility.get_time - l_start) * 10);
            raise;
    end execute_statement;

    function build_response_info(p_total        in number,
                                 p_executed     in number,
                                 p_duration_ms  in number) return json_object_t is
        l_obj json_object_t := json_object_t();
    begin
        l_obj.put('total_statements', p_total);
        l_obj.put('executed_count', p_executed);
        l_obj.put('warning_count', g_warning_count);
        l_obj.put('duration_ms', p_duration_ms);
        return l_obj;
    end build_response_info;

    function run_content(p_fname          in varchar2,
                         p_script_content in clob) return json_object_t is
        l_normalized clob;
        l_statements t_statement_list;
        l_total      number := 0;
        l_executed   number := 0;

        l_start number := dbms_utility.get_time;
    begin
        reset_logs;
        -- savepoint rest_compile_run;

        l_normalized := normalize_input(p_script_content);

        l_statements := split_into_statements(l_normalized);
        l_total      := l_statements.count;

        for i in 1 .. l_statements.count loop
            if l_statements(i).stmt_type = c_stmt_incomplete then
                -- no ';' or '/' line at the end of the file, or ended by a
                -- '.' line: not run, as in SQL*Plus
                g_warning_count := g_warning_count + 1;
                log_result(p_type => c_stmt_incomplete,
                           p_status => 'WARNING',
                           p_msg => case
                                      when l_statements(i).ended_by = '.' then
                                        'Statement in ' || p_fname || ' is ended by a "." line'
                                        || ' and was not run'
                                      else
                                        'Statement at the end of '
                                        || nvl(l_statements(i).file_name, p_fname) || ' is not terminated'
                                        || ' (no ";" or "/" line) and was not run'
                                    end,
                           p_stmt => l_statements(i).stmt_text,
                           p_duration_ms => 0,
                           p_file_name => l_statements(i).file_name);
            elsif l_statements(i).stmt_type = c_stmt_block_overrun then
                -- an anonymous block without '/' took in the code after its
                -- END; up to the end of the file or a '.' line: SQL*Plus does
                -- not run it either. An error that stops the run (#103,
                -- docs/adr/0004).
                log_result(p_type => c_stmt_block_overrun,
                           p_status => 'ERROR',
                           p_msg => block_overrun_message(p_fname, l_statements(i)),
                           p_stmt => l_statements(i).stmt_text,
                           p_duration_ms => 0,
                           p_file_name => l_statements(i).file_name);
                raise_application_error(-20103, block_overrun_message(p_fname, l_statements(i)));
            else
                execute_statement(p_fname, l_statements(i));
                l_executed := l_executed + 1;
            end if;
        end loop;

        return build_response_info(l_total,
                                   l_executed,
                                   (dbms_utility.get_time - l_start) * 10);
    end run_content;

    function run_payload(p_request_name in varchar2,
                         p_payload      in blob,
                         p_content_type in varchar2) return json_object_t is
        l_response       json_object_t := json_object_t();
        l_info           json_object_t;
        l_effective_name varchar2(4000 char) := p_request_name;
        l_script_content clob;
        l_is_zip         boolean := is_zip_payload(p_payload      => p_payload,
                                                   p_content_type => p_content_type);
    begin
        reset_logs;

        if l_is_zip then
            extract_single_file_from_zip(p_zip_blob         => p_payload,
                                         p_request_name     => p_request_name,
                                         p_out_file_name    => l_effective_name,
                                         p_out_file_content => l_script_content);
        else
            l_script_content := blob_to_clob_utf8(p_payload);
        end if;

        if l_effective_name is null then
            l_effective_name := p_request_name;
        end if;

        l_info := run_content(p_fname          => l_effective_name,
                              p_script_content => l_script_content);

        l_response.put('success', true);
        l_response.put('file_name', l_effective_name);
        l_response.put('is_zip', l_is_zip);
        l_response.put('info', l_info);
        append_runtime_logs(l_response);

        return l_response;
    exception
        when others then
            return build_error_response;
    end run_payload;

    procedure run_payload_rest(p_request_name in varchar2,
                               p_payload      in blob,
                               p_content_type in varchar2) is
        l_response json_object_t;
        -- an empty request body comes as null: log it as 0 bytes
        l_log_payload blob := case when p_payload is null then empty_blob() else p_payload end;
    begin
        if not check_client_token then
            log_request('compile', p_request_name, l_log_payload, false);
            return;
        end if;
        owa_util.mime_header('application/json', false);
        sys.htp.p('Cache-Control: no-cache');
        owa_util.http_header_close;

        l_response := run_payload(p_request_name => p_request_name,
                                  p_payload      => p_payload,
                                  p_content_type => p_content_type);
        emit_json_response(l_response);
        log_request('compile', p_request_name, l_log_payload, nvl(l_response.get_boolean('success'), false));
    end run_payload_rest;

    procedure run_content_rest(p_fname          in varchar2,
                               p_script_content in clob) is
        l_response json_object_t := json_object_t();
        l_info     json_object_t;
    begin
        if not check_client_token then
            return;
        end if;
        owa_util.mime_header('application/json', false);
        sys.htp.p('Cache-Control: no-cache');
        owa_util.http_header_close;

        l_info := run_content(p_fname           => p_fname, 
                              p_script_content  => p_script_content);

        l_response.put('info', l_info);
        l_response.put('success', true);
        append_runtime_logs(l_response);
        emit_json_response(l_response);
    exception
        when others then
            emit_json_response(build_error_response);
    end run_content_rest;



    function import_target(p_to_workspace in varchar2,
                           p_to_schema    in varchar2) return json_object_t is
        -- rest_compile is definer's rights: current_user is its owner
        l_schema     varchar2(128 char) := sys_context('userenv', 'current_user');
        l_workspaces apex_t_varchar2;
        l_workspace  varchar2(255 char);
        l_target     json_object_t := json_object_t();
    begin
        if p_to_schema is not null and upper(p_to_schema) != l_schema then
            return rejection(400, 'target_schema ' || p_to_schema || ' is not allowed: '
                         || 'rest_compile imports only into its own schema ' || l_schema);
        end if;

        select upper(workspace_name)
          bulk collect into l_workspaces
          from apex_workspace_schemas
         where schema = l_schema
         order by workspace_name;

        if l_workspaces.count = 0 then
            raise_application_error(-20001, 'Schema ' || l_schema || ' is not assigned to an APEX workspace');
        end if;

        if p_to_workspace is not null then
            if upper(p_to_workspace) not member of l_workspaces then
                return rejection(400, 'target_workspace ' || p_to_workspace || ' is not allowed: '
                             || 'rest_compile imports only into its own workspace '
                             || apex_string.join(l_workspaces, ', '));
            end if;
            l_workspace := upper(p_to_workspace);
        elsif l_workspaces.count > 1 then
            return rejection(400, 'Schema ' || l_schema || ' belongs to several workspaces ('
                         || apex_string.join(l_workspaces, ', ')
                         || '): send target-workspace with one of them');
        else
            l_workspace := l_workspaces(1);
        end if;

        l_target.put('workspace', l_workspace);
        l_target.put('schema', l_schema);
        return l_target;
    end import_target;

    function import_app(p_app_file_content in clob,
                        p_to_workspace     in varchar2,
                        p_to_schema        in varchar2,
                        p_application_id   in number) return json_object_t is
        l_target   json_object_t := import_target(p_to_workspace, p_to_schema);
        l_files    apex_t_export_files := apex_t_export_files();
        l_response json_object_t := json_object_t();
    begin
        if is_rejection(l_target) then
            return l_target;
        end if;

        l_files.extend(1);
        l_files( 1 ) := apex_t_export_file( 'import-app.sql', p_app_file_content );

        log('Workspace: ' || l_target.get_string('workspace'));
        log('Schema: ' || l_target.get_string('schema'));
        log('Application ID: ' || p_application_id);

        apex_util.set_workspace(l_target.get_string('workspace'));
        apex_application_install.set_schema(l_target.get_string('schema'));
        apex_application_install.set_application_id(p_application_id);

        apex_application_install.install(p_source             => l_files,
                                         p_overwrite_existing => true );

        l_response.put('success', true);
        append_runtime_logs(l_response);
        return l_response;
    end import_app;

    -- defined with the export helpers below
    function clob_to_blob(p_clob in clob) return blob;

     procedure import_app_rest( p_app_file_content   in clob,
                                p_to_workspace       in varchar2,
                                p_to_schema          in varchar2,
                                p_application_id     in number) is
        l_response json_object_t;
    begin
        if not check_client_token then
            log_request('impapp', null, clob_to_blob(p_app_file_content), false);
            return;
        end if;
        reset_logs;

        l_response := import_app(p_app_file_content => p_app_file_content,
                                 p_to_workspace     => p_to_workspace,
                                 p_to_schema        => p_to_schema,
                                 p_application_id   => p_application_id);

        emit_and_log_response(l_response, 'impapp', null, clob_to_blob(p_app_file_content));
    exception
        when others then
            emit_json_error_response;
            log_request('impapp', null, clob_to_blob(p_app_file_content), false);
    end import_app_rest;

    -- #####################################################################
    -- API info / versioning
    -- #####################################################################

    function get_version return varchar2 is
    begin
        return c_version;
    end get_version;

    function get_api_level return number is
    begin
        return c_api_level;
    end get_api_level;

    procedure get_info_rest is
        l_response json_object_t := json_object_t();
    begin
        if not check_client_token then
            return;
        end if;
        owa_util.mime_header('application/json', false);
        sys.htp.p('Cache-Control: no-cache');
        owa_util.http_header_close;

        l_response.put('success', true);
        l_response.put('version', c_version);
        l_response.put('api_level', c_api_level);
        emit_json_response(l_response);
    end get_info_rest;

    -- #####################################################################
    -- shared helpers for the export endpoints
    -- #####################################################################

    procedure emit_json_header is
    begin
        owa_util.mime_header('application/json', false);
        sys.htp.p('Cache-Control: no-cache');
        owa_util.http_header_close;
    end emit_json_header;

    -- exports compute their payload first; nothing is written to the
    -- response before this point, so the error path can still emit JSON.
    procedure emit_zip_response(p_zip       in blob,
                                p_file_name in varchar2) is
        -- wpg_docload.download_file requires an in out parameter
        l_zip blob := p_zip;
    begin
        owa_util.mime_header('application/zip', false);
        sys.htp.p('Content-Disposition: attachment; filename="' || p_file_name || '"');
        sys.htp.p('Cache-Control: no-cache');
        owa_util.http_header_close;
        wpg_docload.download_file(l_zip);
    end emit_zip_response;

    procedure emit_json_error_response is
        l_response json_object_t := build_error_response;
    begin
        emit_json_header;
        emit_json_response(l_response);
    end emit_json_error_response;

    function clob_to_blob(p_clob in clob) return blob is
        l_blob         blob;
        l_lang_context integer := dbms_lob.default_lang_ctx;
        l_warning      integer := dbms_lob.warn_inconvertible_char;
        l_dest_offset  integer := 1;
        l_src_offset   integer := 1;
    begin
        if p_clob is not null then
            dbms_lob.createtemporary(l_blob, true);
            dbms_lob.converttoblob(dest_lob     => l_blob,
                                   src_clob     => p_clob,
                                   amount       => dbms_lob.lobmaxsize,
                                   dest_offset  => l_dest_offset,
                                   src_offset   => l_src_offset,
                                   blob_csid    => nls_charset_id('AL32UTF8'),
                                   lang_context => l_lang_context,
                                   warning      => l_warning);
        end if;
        return l_blob;
    end clob_to_blob;

    -- resolves the application (by id or alias) and sets the APEX security
    -- group so that apex_export / wwv_flow_api work inside the ORDS call
    procedure init_apex_context(p_app_id     in  varchar2,
                                p_app_id_out out number) is
        l_workspace_id apex_applications.workspace_id%type;
    begin
        select application_id, workspace_id
          into p_app_id_out, l_workspace_id
          from apex_applications
         where to_char(application_id) = p_app_id
            or upper(alias) = upper(p_app_id);

        apex_util.set_security_group_id(p_security_group_id => l_workspace_id);
    end init_apex_context;

    -- #####################################################################
    -- compile schema (port of dbFlux compile.sh)
    -- #####################################################################

    function get_schema_errors(p_db_folder        in varchar2,
                               p_warning_string   in varchar2,
                               p_warning_excludes in varchar2) return json_array_t is
        l_return    json_array_t := json_array_t();
        l_db_folder varchar2(255 char) := nvl(p_db_folder, 'db');
    begin
        for cur in (with excl as (select to_number(trim(column_value)) excl_no
                                    from table(apex_string.split(nvl(p_warning_excludes, '-1'), ','))),
                         errms as (select attribute, line||':'||position lpos, name, type,
                                          replace(substr(text, 1, instr(text, ':', 1, 1) -1), ' ') errtype,
                                          replace(substr(text, instr(text, ': ', 1, 1) + 2), chr(10), ' ') errtext,
                                          case
                                            when type = 'PACKAGE BODY' and exists(select 1 from user_source s where s.name = ue.name and s.type = 'PACKAGE' and instr(replace(lower(s.text), ' '), '--%suite') > 0) then l_db_folder||'/'||lower(user)||'/tests/packages/'||lower(name)||'.pkb'
                                            when type = 'PACKAGE'      and exists(select 1 from user_source s where s.name = ue.name and s.type = 'PACKAGE' and instr(replace(lower(s.text), ' '), '--%suite') > 0) then l_db_folder||'/'||lower(user)||'/tests/packages/'||lower(name)||'.pks'
                                            when type = 'PACKAGE BODY' then l_db_folder||'/'||lower(user)||'/sources/packages/'||lower(name)||'.pkb'
                                            when type = 'PACKAGE'      then l_db_folder||'/'||lower(user)||'/sources/packages/'||lower(name)||'.pks'
                                            when type = 'TYPE BODY'    then l_db_folder||'/'||lower(user)||'/sources/types/'||lower(name)||'.tpb'
                                            when type = 'TYPE'         then l_db_folder||'/'||lower(user)||'/sources/types/'||lower(name)||'.tps'
                                            when type = 'FUNCTION'     then l_db_folder||'/'||lower(user)||'/sources/functions/'||lower(name)||'.sql'
                                            when type = 'PROCEDURE'    then l_db_folder||'/'||lower(user)||'/sources/procedures/'||lower(name)||'.sql'
                                            when type = 'VIEW'         then l_db_folder||'/'||lower(user)||'/views/'||lower(name)||'.sql'
                                            when type = 'TRIGGER'      then l_db_folder||'/'||lower(user)||'/sources/triggers/'||lower(name)||'.sql'
                                          end wsfile
                                     from user_errors ue
                                    where attribute in ('ERROR', nvl(p_warning_string, 'NIX'))
                                      and message_number not in (select excl_no from excl)
                                      and name not like 'BIN$%' -- exclude trash
                                      )
                    select attribute, lpos, name, errtype, errtext, wsfile,
                           max(length(errtype)) over () mlen, max(length(lpos)) over () mlpos
                      from errms
                     order by type, name, lpos)
        loop
            declare
                l_finding json_object_t := json_object_t();
            begin
                l_finding.put('attribute', cur.attribute);
                l_finding.put('typeid',    rpad(cur.errtype, cur.mlen, ' '));
                l_finding.put('fileinfo',  cur.wsfile || ':' || rpad(cur.lpos, cur.mlpos, ' '));
                l_finding.put('errtext',   cur.errtext);
                l_return.append(l_finding);
            end;
        end loop;

        return l_return;
    end get_schema_errors;

    function is_valid_warning_setting(p_value in varchar2) return boolean is
    begin
        -- no whitespace or control characters at all, so that $ cannot
        -- match before a trailing line feed
        return regexp_instr(p_value, '[[:space:][:cntrl:]]') = 0
           and regexp_like(p_value, '^' || c_warning_entry || '(,' || c_warning_entry || ')*$', 'i');
    end is_valid_warning_setting;

    -- dbms_utility.compile_schema compiles an invalid object with the
    -- settings it was last compiled with, not with the session's: only an
    -- explicit ALTER ... COMPILE picks up the setting of enable-warnings
    -- (#130). The PL/SQL objects to compile that way: all of them with
    -- compile-all, otherwise the invalid ones. rest_compile itself is left
    -- out: it is running, and compiling it would wait for itself.
    function plsql_objects_to_recompile(p_compile_all in boolean) return t_plsql_objects is
        l_objects t_plsql_objects;
    begin
        select object_type, object_name
          bulk collect into l_objects
          from user_objects
         where object_type in ('TYPE', 'PACKAGE', 'PROCEDURE', 'FUNCTION', 'TRIGGER', 'TYPE BODY', 'PACKAGE BODY')
           and (p_compile_all or status = 'INVALID')
           and object_name not in ('REST_COMPILE')
           and object_name not like 'BIN$%'
         order by case object_type
                    when 'TYPE'         then 1
                    when 'PACKAGE'      then 2
                    when 'PROCEDURE'    then 3
                    when 'FUNCTION'     then 3
                    when 'TRIGGER'      then 4
                    when 'TYPE BODY'    then 5
                    when 'PACKAGE BODY' then 6
                  end, object_name;
        return l_objects;
    end plsql_objects_to_recompile;

    -- compiles the given objects with the given warning setting and keeps
    -- every other setting they were compiled with (REUSE SETTINGS: their
    -- PLSQL_CCFLAGS, optimize level, ...). p_setting is the string
    -- dbms_warning.get_warning_setting_string returns after it accepted the
    -- value of enable-warnings, not the header text. A compile error is left
    -- in user_errors, where get_schema_errors finds it.
    procedure compile_with_warnings(p_objects in t_plsql_objects,
                                    p_setting in varchar2) is
        l_name    varchar2(130);
        l_clause  varchar2(32767);
        l_sql     varchar2(32767);
        e_compiled_with_errors exception;
        pragma exception_init(e_compiled_with_errors, -24344);
    begin
        if not regexp_like(p_setting, '^[A-Za-z0-9:,() ]+$') then
            raise_application_error(-20001, 'Unexpected warning setting from dbms_warning: ' || p_setting);
        end if;
        l_clause := ' plsql_warnings = ' || dbms_assert.enquote_literal(p_setting) || ' reuse settings';

        for i in 1 .. p_objects.count loop
            l_name := dbms_assert.enquote_name(p_objects(i).object_name, false);
            l_sql  := case p_objects(i).object_type
                        when 'PACKAGE'      then 'alter package ' || l_name || ' compile specification'
                        when 'PACKAGE BODY' then 'alter package ' || l_name || ' compile body'
                        when 'TYPE'         then 'alter type '    || l_name || ' compile specification'
                        when 'TYPE BODY'    then 'alter type '    || l_name || ' compile body'
                        else 'alter ' || lower(p_objects(i).object_type) || ' ' || l_name || ' compile'
                      end || l_clause;
            begin
                execute immediate l_sql;
            exception
                when e_compiled_with_errors then
                    null;
            end;
        end loop;
    end compile_with_warnings;

    function compile_schema(p_compile_all      in varchar2,
                            p_db_folder        in varchar2,
                            p_enable_warnings  in varchar2,
                            p_warning_string   in varchar2,
                            p_warning_excludes in varchar2) return json_object_t is
        l_response    json_object_t := json_object_t();
        l_info        json_object_t := json_object_t();
        l_errors      json_array_t;
        l_failed_response json_object_t;
        l_compile_all boolean := upper(nvl(p_compile_all, 'FALSE')) = 'TRUE';
        l_start       number  := dbms_utility.get_time;
        l_warnings    varchar2(32767) := trim(p_enable_warnings);
        l_saved       varchar2(32767);
        l_to_recompile t_plsql_objects;
    begin
        reset_logs;

        if l_warnings is not null and not is_valid_warning_setting(l_warnings) then
            return rejection(400, 'enable-warnings must be ' || c_warning_format
                || '; nothing was compiled');
        end if;

        -- the setting applies to this compile only: the pooled ORDS session
        -- gets its own setting back afterwards (one restore below, whatever
        -- happened in between)
        if l_warnings is not null then
            l_saved := dbms_warning.get_warning_setting_string;
        end if;

        begin
            if l_warnings is not null then
                begin
                    dbms_warning.set_warning_setting_string(l_warnings, 'SESSION');
                exception
                    when others then
                        -- the value has the right form, but dbms_warning
                        -- refuses it (e.g. an unknown warning number)
                        l_failed_response := rejection(400, 'enable-warnings ' || l_warnings
                            || ' is refused by dbms_warning (' || sqlerrm
                            || '); it must be ' || c_warning_format
                            || '; nothing was compiled');
                end;
            end if;

            if l_failed_response is null then
                -- Never call dbms_session.reset_package here: its deferred reset fires
                -- when the ORDS handler call ends and wipes ALL package state of the
                -- pooled session — including the htp/OWA page buffer holding the JSON
                -- response — before ORDS fetches it (client sees HTTP 555). Stale state
                -- of recompiled packages is handled by Oracle itself: the next call
                -- raises ORA-04068 once and reinitializes automatically.
                if l_warnings is not null then
                    l_to_recompile := plsql_objects_to_recompile(l_compile_all);
                end if;

                dbms_utility.compile_schema(schema => user, compile_all => l_compile_all);

                if l_warnings is not null then
                    compile_with_warnings(l_to_recompile, dbms_warning.get_warning_setting_string);
                    -- an ALTER ... COMPILE of a specification can invalidate
                    -- what depends on it: make that valid again
                    dbms_utility.compile_schema(schema => user, compile_all => false);
                end if;

                l_errors := get_schema_errors(p_db_folder        => p_db_folder,
                                              p_warning_string   => p_warning_string,
                                              p_warning_excludes => p_warning_excludes);
            end if;
        exception
            when others then
                l_failed_response := build_error_response;
        end;

        if l_warnings is not null then
            dbms_warning.set_warning_setting_string(l_saved, 'SESSION');
        end if;

        if l_failed_response is not null then
            return l_failed_response;
        end if;

        l_info.put('compile_all', l_compile_all);
        l_info.put('error_count', l_errors.get_size);
        l_info.put('duration_ms', (dbms_utility.get_time - l_start) * 10);

        l_response.put('success', true);
        l_response.put('schema', user);
        l_response.put('errors', l_errors);
        l_response.put('info', l_info);
        append_runtime_logs(l_response);
        return l_response;
    exception
        when others then
            return build_error_response;
    end compile_schema;

    procedure compile_schema_rest(p_compile_all      in varchar2,
                                  p_db_folder        in varchar2,
                                  p_enable_warnings  in varchar2,
                                  p_warning_string   in varchar2,
                                  p_warning_excludes in varchar2) is
        l_response json_object_t;
    begin
        if not check_client_token then
            log_request('compileschema', null, null, false);
            return;
        end if;

        l_response := compile_schema(p_compile_all      => p_compile_all,
                                     p_db_folder        => p_db_folder,
                                     p_enable_warnings  => p_enable_warnings,
                                     p_warning_string   => p_warning_string,
                                     p_warning_excludes => p_warning_excludes);

        emit_and_log_response(l_response, 'compileschema', null, null);
    exception
        when others then
            emit_json_error_response;
            log_request('compileschema', null, null, false);
    end compile_schema_rest;

    -- #####################################################################
    -- APEX application / plugin export (apex_export)
    -- #####################################################################

    function files_to_zip(p_files in apex_t_export_files) return blob is
        l_zip blob;
    begin
        dbms_lob.createtemporary(l_zip, true);
        for i in 1 .. p_files.count loop
            apex_zip.add_file(p_zipped_blob => l_zip,
                              p_file_name   => p_files(i).name,
                              p_content     => clob_to_blob(p_files(i).contents));
        end loop;

        if p_files.count = 0 then
            raise_application_error(-20002, 'Nothing found to export');
        end if;

        apex_zip.finish(p_zipped_blob => l_zip);
        return l_zip;
    end files_to_zip;

    procedure export_app_rest(p_app_id         in varchar2,
                              p_export_options in varchar2) is
        l_app_id                  number;
        l_files                   apex_t_export_files;
        l_tokens                  apex_t_varchar2;
        l_token                   varchar2(255 char);
        l_idx                     pls_integer;
        -- SQLcl "apex export" includes the export date unless -skipExportDate is set
        l_with_date               boolean := true;
        l_with_original_ids       boolean := false;
        l_with_translations       boolean := false;
        l_with_comments           boolean := false;
        l_with_acl_assignments    boolean := false;
        l_with_supporting_objects varchar2(1 char);
    begin
        if not check_client_token then
            return;
        end if;
        reset_logs;
        init_apex_context(p_app_id, l_app_id);

        -- map SQLcl "apex export" flags onto apex_export parameters,
        -- tolerating (and logging) unknown flags
        l_tokens := apex_string.split(regexp_replace(trim(p_export_options), '[[:space:]]+', ' '), ' ');
        l_idx := 1;
        while l_idx <= l_tokens.count loop
            l_token := lower(l_tokens(l_idx));
            case
                when l_token is null or l_token = '-split' then null;
                when l_token = '-skipexportdate'       then l_with_date := false;
                when l_token = '-exporiginalids'       then l_with_original_ids := true;
                when l_token = '-exptranslations'      then l_with_translations := true;
                when l_token = '-expcomments'          then l_with_comments := true;
                when l_token = '-expaclassignments'    then l_with_acl_assignments := true;
                when l_token = '-expsupportingobjects' then
                    if l_idx < l_tokens.count then
                        l_idx := l_idx + 1;
                        l_with_supporting_objects := upper(substr(l_tokens(l_idx), 1, 1));
                    end if;
                else
                    log('Ignoring unknown export option: ' || l_tokens(l_idx));
            end case;
            l_idx := l_idx + 1;
        end loop;

        l_files := apex_export.get_application(p_application_id          => l_app_id,
                                               p_split                   => true,
                                               p_with_date               => l_with_date,
                                               p_with_original_ids       => l_with_original_ids,
                                               p_with_translations       => l_with_translations,
                                               p_with_comments           => l_with_comments,
                                               p_with_acl_assignments    => l_with_acl_assignments,
                                               p_with_supporting_objects => l_with_supporting_objects);

        emit_zip_response(files_to_zip(l_files), 'f' || l_app_id || '.zip');
    exception
        when others then
            emit_json_error_response;
    end export_app_rest;

    procedure export_plugin_rest(p_app_id      in varchar2,
                                 p_plugin_name in varchar2) is
        l_app_id    number;
        l_plugin_id apex_appl_plugins.plugin_id%type;
        l_files     apex_t_export_files;
    begin
        if not check_client_token then
            return;
        end if;
        reset_logs;
        init_apex_context(p_app_id, l_app_id);

        begin
            select plugin_id
              into l_plugin_id
              from apex_appl_plugins
             where application_id = l_app_id
               and name = p_plugin_name;
        exception
            when no_data_found then
                raise_application_error(-20002, 'Plugin not found (' || p_app_id || '/' || p_plugin_name || ')');
        end;

        l_files := apex_export.get_application(p_application_id => l_app_id,
                                               p_split          => false,
                                               p_components     => apex_t_varchar2('PLUGIN:' || l_plugin_id));

        emit_zip_response(files_to_zip(l_files), 'f' || l_app_id || '.zip');
    exception
        when others then
            emit_json_error_response;
    end export_plugin_rest;

    -- #####################################################################
    -- APEX static / plugin files (port of dbFlux export_app_static_function.sql)
    -- #####################################################################

    procedure export_static_files_rest(p_app_id    in varchar2,
                                       p_file_name in varchar2) is
        l_app_id number;
        l_zip    blob;
        l_found  boolean := false;
    begin
        if not check_client_token then
            return;
        end if;
        reset_logs;
        init_apex_context(p_app_id, l_app_id);

        dbms_lob.createtemporary(l_zip, true);
        for cur in (select file_name, file_content
                      from apex_application_static_files
                     where application_id = l_app_id
                       and (file_name = p_file_name or p_file_name is null)
                       and file_name not like '%.min.css'
                       and file_name not like '%.min.js'
                       and file_name not like '%.js.map')
        loop
            l_found := true;
            apex_zip.add_file(p_zipped_blob => l_zip,
                              p_file_name   => cur.file_name,
                              p_content     => cur.file_content);
        end loop;

        if not l_found then
            raise_application_error(-20002, 'Nothing found to export (' || p_app_id || '/' || p_file_name || ')');
        end if;

        apex_zip.finish(p_zipped_blob => l_zip);
        emit_zip_response(l_zip, 'f' || l_app_id || '_static.zip');
    exception
        when others then
            emit_json_error_response;
    end export_static_files_rest;

    procedure export_plugin_files_rest(p_app_id      in varchar2,
                                       p_plugin_name in varchar2,
                                       p_file_name   in varchar2) is
        l_app_id number;
        l_zip    blob;
        l_found  boolean := false;
    begin
        if not check_client_token then
            return;
        end if;
        reset_logs;
        init_apex_context(p_app_id, l_app_id);

        dbms_lob.createtemporary(l_zip, true);
        for cur in (select file_name, file_content
                      from apex_appl_plugin_files
                     where application_id = l_app_id
                       and plugin_name = upper(p_plugin_name)
                       and (file_name = p_file_name or p_file_name is null)
                       and file_name not like '%.min.css'
                       and file_name not like '%.min.js'
                       and file_name not like '%.js.map')
        loop
            l_found := true;
            apex_zip.add_file(p_zipped_blob => l_zip,
                              p_file_name   => cur.file_name,
                              p_content     => cur.file_content);
        end loop;

        if not l_found then
            raise_application_error(-20002, 'Nothing found to export (' || p_app_id || '/' || p_plugin_name || '/' || p_file_name || ')');
        end if;

        apex_zip.finish(p_zipped_blob => l_zip);
        emit_zip_response(l_zip, 'f' || l_app_id || '_plugin.zip');
    exception
        when others then
            emit_json_error_response;
    end export_plugin_files_rest;

    procedure remove_static_file_rest(p_app_id    in varchar2,
                                      p_file_name in varchar2,
                                      p_file_ext  in varchar2) is
        l_response    json_object_t := json_object_t();
        l_removed     json_array_t  := json_array_t();
        l_app_id      number;
        l_found       boolean := false;
        -- ORDS pools sessions: current_schema must be restored in any case
        l_prev_schema varchar2(128 char) := sys_context('userenv', 'current_schema');

        procedure restore_schema is
        begin
            execute immediate 'alter session set current_schema = '
                || sys.dbms_assert.enquote_name(l_prev_schema, false);
        exception
            when others then
                null;
        end restore_schema;
    begin
        if not check_client_token then
            log_request('rmstaticfile', p_file_name, null, false);
            return;
        end if;
        reset_logs;
        emit_json_header;

        init_apex_context(p_app_id, l_app_id);

        execute immediate 'alter session set current_schema = '
            || sys.dbms_assert.enquote_name(apex_application.g_flow_schema_owner, false);

        for cur in (select application_file_id, application_id, file_name
                      from apex_application_static_files
                     where application_id = l_app_id
                       and replace(file_name, replace(p_file_name, '.' || p_file_ext))
                           in ('.' || p_file_ext, '.' || p_file_ext || '.map', '.min.' || p_file_ext))
        loop
            l_found := true;
            wwv_flow_api.remove_app_static_file(p_id => cur.application_file_id, p_flow_id => cur.application_id);
            l_removed.append(cur.file_name);
        end loop;

        restore_schema;

        l_response.put('success', true);
        l_response.put('found', l_found);
        l_response.put('removed', l_removed);
        append_runtime_logs(l_response);
        emit_json_response(l_response);
        log_request('rmstaticfile', p_file_name, null, true);
    exception
        when others then
            declare
                l_error json_object_t := build_error_response;
            begin
                restore_schema;
                emit_json_response(l_error);
                log_request('rmstaticfile', p_file_name, null, false);
            end;
    end remove_static_file_rest;

    -- #####################################################################
    -- schema / object DDL export
    -- (port of dbFlux export_anonymous_function.sql, zip writing on apex_zip)
    -- #####################################################################

    procedure exp_zip_add_file(p_zipped_blob in out nocopy blob,
                               p_name        in varchar2,
                               p_content     in blob) is
    begin
        g_exp_objects_found := true;
        apex_zip.add_file(p_zipped_blob => p_zipped_blob,
                          p_file_name   => p_name,
                          p_content     => p_content);
        g_exp_files(g_exp_files.count + 1) := p_name;
    end exp_zip_add_file;

    -- inspired and copyright by https://github.com/connormcd/misc-scripts/blob/master/ddl_cleanup.sql
    function to_lowercase(p_content in clob) return clob is
        l_in_double   boolean := false;
        l_in_string   boolean := false;
        l_need_quotes boolean := false;

        l_res         clob;
        l_content     clob := regexp_replace(p_content,'"([A-Z0-9_$#]+)"','\1');
        l_idx         int := 0;
        l_thischar    varchar2(1 char);
        l_prevchar    varchar2(1 char);
        l_nextchar    varchar2(1 char);
        l_sqt         varchar2(1 char) := '''';
        l_dqt         varchar2(1 char) := '"';
        l_last_l_dqt  int;

        procedure append is
        begin
            if not l_need_quotes and not l_in_string and not l_in_double then
                l_res := l_res || lower(l_thischar);
            else
                l_res := l_res || l_thischar;
            end if;
        end;
    begin
        dbms_lob.createtemporary(l_res, true);

        loop
            l_idx := l_idx + 1;
            if l_idx > 1 then
                l_prevchar := l_thischar;
            end if;
            l_thischar := substr(l_content, l_idx, 1);
            exit when l_thischar is null;
            l_nextchar := substr(l_content, l_idx+1, 1);

            if l_thischar not in (l_dqt,l_sqt) then
                append;
                if l_in_double then
                    if l_thischar not between 'A' and 'Z' and l_thischar not between '0' and '9' and l_thischar not in ('$','#','_') or
                    ( l_prevchar = l_dqt  and ( l_thischar in ('$','#','_') or l_thischar between '0' and '9' ) )
                    then
                        l_need_quotes := true;
                    end if;
                end if;
            elsif l_thischar = l_dqt and not l_in_double and not l_in_string then
                append;
                l_in_double := true;
                l_need_quotes := false;
            elsif l_thischar = l_dqt and l_in_double and not l_in_string then
                l_last_l_dqt := instr(l_res,l_dqt,-1);
                if l_last_l_dqt = 0 then
                    raise_application_error(-20000,'l_last_l_dqt died');
                else
                    if not l_need_quotes then
                        l_res := substr(l_res,1,l_last_l_dqt-1)||lower(substr(l_res,l_last_l_dqt+1));
                    else
                        append;
                    end if;
                    l_need_quotes := false;
                end if;
                l_in_double := false;
            elsif l_thischar = l_sqt then
                append;
                if not l_in_double then
                    if not l_in_string then
                        l_in_string := true;
                    else
                        if l_nextchar = l_sqt then
                            l_in_string := true;
                            l_res := l_res ||  l_nextchar;
                            l_idx := l_idx + 1;
                        else
                            l_in_string := false;
                        end if;
                    end if;
                end if;
            else
                append;
            end if;

        end loop;
        return l_res;
    end to_lowercase;

    function get_lowercase_ddl(p_type varchar2,
                               p_name varchar2) return clob is
    begin
        return to_lowercase('-- Exported with dbms_metadata.get_ddl' || chr(10) || ltrim(dbms_metadata.get_ddl(p_type, p_name), c_exp_crlf||' '));
    end get_lowercase_ddl;

    function get_grants(p_object_name in varchar2) return clob is
        l_content clob;
    begin
        l_content := 'Prompt Revoke all grants found in user_tab_privs_made of object: '||p_object_name||chr(10)
                || 'begin'||chr(10)
                || '  for revoke_rec in (select privilege, table_name, grantee'||chr(10)
                || '                       from user_tab_privs_made'||chr(10)
                || '                      where table_name = '''||upper(p_object_name)||'''  )'||chr(10)
                || '  loop'||chr(10)
                || '    execute immediate ''revoke '' || revoke_rec.privilege || '' on '' || revoke_rec.table_name || '' from '' || revoke_rec.grantee;'||chr(10)
                || '  end loop;'||chr(10)
                || 'end;'||chr(10)
                || '/'||chr(10)
                || ''||chr(10)
                || ''||chr(10)
                || 'Prompt Grants to object: '||p_object_name;

        for cur in (select 'grant ' || privilege || ' on ' || table_name || ' to ' || grantee ||
                        case when grantable = 'YES' then ' with grant option;' else ';' end as grant_script
                    from user_tab_privs_made
                    where table_name = p_object_name
                    order by grantee)
        loop
            l_content := concat(l_content, chr(10) || cur.grant_script);
        end loop;
        l_content := concat(l_content, chr(10)||chr(10));
        return l_content;
    end get_grants;

    function get_table(p_table_name     in varchar,
                       p_include_flinks in boolean default false) return clob is
        l_script    clob;
        l_comments  clob;
    begin
        l_script := get_lowercase_ddl('TABLE', upper(p_table_name));

        -- all we need is before the first ";"
        l_script := substr(l_script, 1, instr(l_script, ';', 1, 1));

        -- replace double_quotes
        l_script := replace(l_script, '"', '');

        -- additionally get comments
        begin
            l_comments := to_lowercase(dbms_metadata.get_dependent_ddl( 'COMMENT', upper(p_table_name)));

            -- replace schema name and double_quotes
            l_comments := replace(l_comments, '"', '');

            dbms_lob.append(l_script, chr(10)||chr(10)||l_comments);
        exception
            when others then
                null; -- ORA-31608: specified object of type COMMENT not found
        end;

        if p_include_flinks and g_exp_files.count > 0 then
            dbms_lob.append(l_script, chr(10)||chr(10));
            for i in 1 .. g_exp_files.count loop
                dbms_lob.append(l_script, '-- File: '||g_exp_files(i)||chr(10));
            end loop;
        end if;
        return l_script;
    end get_table;

    procedure add_tables(p_zip_file in out nocopy blob,
                         p_table_name varchar2 default null) is
    begin
        for cur in (select table_name, 'tables/'||lower(table_name)||'.sql' filename
                      from user_tables
                     where p_table_name is null or upper(table_name) = upper(p_table_name))
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_table(p_table_name     => cur.table_name,
                                                                     p_include_flinks => (p_table_name is not null))));
        end loop;
    end add_tables;

    function get_constraint(p_constraint_name   in varchar,
                            p_constraint_type   in varchar2) return clob is
        l_script clob;
    begin
        l_script := get_lowercase_ddl(case
                                        when p_constraint_type = 'R' then
                                            'REF_CONSTRAINT'
                                        else
                                            'CONSTRAINT'
                                      end,
                                      upper(p_constraint_name)
                                      );

        -- all we need is before the first ";"
        l_script := substr(l_script, 1, instr(l_script, ';', 1, 1));

        return l_script;
    end get_constraint;

    procedure add_constraints(p_zip_file     in out nocopy blob,
                              p_object_name  in            varchar2 default null,
                              p_object_type  in            varchar2 default null) is
    begin
        for cur in (select constraint_name, 'constraints/' ||
                           case
                             when constraint_type = 'P' then 'primaries'
                             when constraint_type = 'U' then 'uniques'
                             when constraint_type = 'R' then 'foreigns'
                             when constraint_type = 'C' then 'checks'
                           end || '/' ||lower(constraint_name)||'.sql' filename,
                           constraint_type
                      from user_constraints
                     where generated != 'GENERATED NAME'
                       and constraint_name not like 'BIN$%'
                       and (   p_object_name     is null
                            or upper(constraint_name) = upper(p_object_name)
                            or upper(table_name||'_'||constraint_name) = upper(p_object_name)
                            or upper(table_name)      = upper(p_object_name)
                           )
                       and (
                                p_object_type is null
                             or p_object_type = 'TABLES'
                             or 'constraints/' || case
                                                    when constraint_type = 'P' then 'primaries'
                                                    when constraint_type = 'U' then 'uniques'
                                                    when constraint_type = 'R' then 'foreigns'
                                                    when constraint_type = 'C' then 'checks'
                                                  end = lower(p_object_type)
                             )
                    order by case
                                when constraint_type = 'P' then 'aaa'
                                when constraint_type = 'U' then 'bbb'
                                when constraint_type = 'R' then 'ccc'
                                when constraint_type = 'C' then 'ddd'
                              end, constraint_name
                    )
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_constraint(cur.constraint_name, cur.constraint_type)));
        end loop;
    end add_constraints;

    function get_index(p_index_name   in varchar) return clob is
        l_script clob;
    begin
        l_script := get_lowercase_ddl('INDEX', upper(p_index_name));

        -- only to the first occurence of ;
        l_script := substr(l_script, 1, instr(l_script, ';', 1, 1));

        return l_script;
    end get_index;

    procedure add_indexes(p_zip_file     in out nocopy blob,
                          p_object_name  in            varchar2 default null,
                          p_object_type  in            varchar2 default null) is
    begin
        for cur in (select i.index_name index_name, 'indexes/'||
                           case
                             when c.constraint_type = 'P' then 'primaries'
                             when i.uniqueness = 'UNIQUE' then 'uniques'
                             else 'defaults'
                           end ||'/' ||lower(i.index_name)||'.sql' filename
                      from user_indexes i left join user_constraints c on i.index_name = c.index_name
                     where index_type != 'LOB'
                       and (   p_object_name    is null
                            or upper(i.index_name)  = upper(p_object_name)
                            or upper(i.table_name||'_'||i.index_name)  = upper(p_object_name)
                            or upper(i.table_name)  = upper(p_object_name)
                           )
                       and (
                                p_object_type is null
                             or p_object_type in ('TABLES')
                             or 'indexes/' || case
                                                    when constraint_type = 'P' then 'primaries'
                                                    when i.uniqueness = 'UNIQUE' then 'uniques'
                                                    else 'defaults'
                                                  end = lower(p_object_type)
                             )
                    order by case
                               when constraint_type = 'P' then 'aaa'
                               when i.uniqueness = 'UNIQUE' then 'bbb'
                               else 'ccc'
                             end, i.index_name
                    )
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_index(p_index_name   => cur.index_name)));
        end loop;
    end add_indexes;

    function get_source(p_source_name        in varchar2,
                        p_source_type        in varchar2,
                        p_grant_with_object  in boolean  default false)
                        return clob is
        l_script clob;
    begin
        -- add target version to ddl to ommit "editionable" clause
        l_script := ltrim(dbms_metadata.get_ddl(p_source_type, upper(p_source_name), user, '11.2.0'), c_exp_crlf||' ');

        -- remove double quotes
        l_script := replace(l_script, '"'||upper(p_source_name)||'"', lower(p_source_name));

        -- change the first line of the content to lowercase
        l_script := lower(substr(l_script, 1, instr(l_script, chr(10)) - 1)) || substr(l_script, instr(l_script, chr(10)));

        if p_grant_with_object and p_source_type not in ('PACKAGE_BODY', 'TYPE_BODY', 'TRIGGER') then
            l_script := concat(l_script, chr(10) || get_grants(p_source_name));
        end if;

        return l_script;
    end get_source;

    procedure add_sources(p_zip_file           in out nocopy blob,
                          p_object_name        in            varchar2 default null,
                          p_object_type        in            varchar2 default null,
                          p_grant_with_object  in            boolean  default false) is
    begin
        for cur in (select object_name,
                            case
                              when object_type = 'PACKAGE BODY' then 'PACKAGE_BODY'
                              when object_type = 'PACKAGE' then 'PACKAGE_SPEC'
                              when object_type = 'TYPE BODY' then 'TYPE_BODY'
                              when object_type = 'TYPE' then 'TYPE_SPEC'
                              else object_type
                            end source_type,
                            'sources/'||
                            case
                              when object_type in ('PACKAGE', 'PACKAGE BODY') then 'packages'
                              when object_type in ('TYPE', 'TYPE BODY') then 'types'
                              else lower(object_type)||'s' -- plural
                            end||'/'||lower(object_name)||'.'||
                            case
                              when object_type = 'PACKAGE BODY' then 'pkb'
                              when object_type = 'PACKAGE' then 'pks'
                              when object_type = 'TYPE BODY' then 'tpb'
                              when object_type = 'TYPE' then 'tps'
                              else 'sql'
                            end filename
                      from user_objects
                     where object_type in ('TYPE', 'TYPE BODY', 'PACKAGE BODY', 'PACKAGE', 'FUNCTION', 'PROCEDURE', 'TRIGGER')
                       and object_name not in (select name
                                                 from user_source
                                                where name = object_name
                                                  and type = 'PACKAGE'
                                                  and instr(replace(lower(text), ' '), '--%suite(') > 0) -- exclude test suites
                       and object_name not like 'SYS\_PLSQL\_%' escape '\'
                       and (    p_object_name is null
                             or (    upper(object_name) = upper(p_object_name)
                                 and object_type like case lower(p_object_type)
                                                              when 'sources/packages'   then 'PACKAGE%'
                                                              when 'sources/types'      then 'TYPE%'
                                                              when 'sources/procedures' then 'PROCEDURE%'
                                                              when 'sources/functions'  then 'FUNCTION%'
                                                              when 'sources/triggers'   then 'TRIGGER%'
                                                       end
                                )
                           )
                    )
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_source(p_source_name       => cur.object_name,
                                                                      p_source_type       => cur.source_type,
                                                                      p_grant_with_object => p_grant_with_object)));
        end loop;
    end add_sources;

    /* just like source but another folder and names start with TEST_*/
    procedure add_tests(p_zip_file     in out nocopy blob,
                        p_object_name  in            varchar2 default null,
                        p_object_type  in            varchar2 default null) is
    begin
        for cur in (select object_name,
                            case
                              when object_type = 'PACKAGE BODY' then 'PACKAGE_BODY'
                              when object_type = 'PACKAGE' then 'PACKAGE_SPEC'
                              when object_type = 'TYPE BODY' then 'TYPE_BODY'
                              when object_type = 'TYPE' then 'TYPE_SPEC'
                              else object_type
                            end source_type,
                            'tests/'||
                            case
                              when object_type in ('PACKAGE', 'PACKAGE BODY') then 'packages'
                              when object_type in ('TYPE', 'TYPE BODY') then 'types'
                              else lower(object_type)||'s' -- plural
                            end||'/'||lower(object_name)||'.'||
                            case
                              when object_type = 'PACKAGE BODY' then 'pkb'
                              when object_type = 'PACKAGE' then 'pks'
                              when object_type = 'TYPE BODY' then 'tpb'
                              when object_type = 'TYPE' then 'tps'
                              else 'sql'
                            end filename
                      from user_objects
                     where object_type in ('TYPE', 'TYPE BODY', 'PACKAGE BODY', 'PACKAGE', 'FUNCTION', 'PROCEDURE')
                       and object_name in (select name
                                              from user_source
                                             where name = object_name
                                               and type = 'PACKAGE'
                                               and instr(replace(lower(text), ' '), '--%suite(') > 0) -- include test suites
                       and (    p_object_name is null
                             or (    upper(object_name) = upper(p_object_name)
                                 and object_type like case lower(p_object_type)
                                                              when 'tests/packages'   then 'PACKAGE%'
                                                              when 'tests/types'      then 'TYPE%'
                                                              when 'tests/procedures' then 'PROCEDURE%'
                                                              when 'tests/functions'  then 'FUNCTION%'
                                                       end
                                )
                           )
                    )
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_source(p_source_name => cur.object_name,
                                                                      p_source_type => cur.source_type)));
        end loop;
    end add_tests;

    function get_sequence(p_sequence_name in varchar2)
                        return clob is
        l_script clob;
    begin
        l_script := get_lowercase_ddl('SEQUENCE', upper(p_sequence_name));

        -- remove double quotes
        l_script := replace(l_script, '"'||upper(p_sequence_name)||'"', lower(p_sequence_name));

        return l_script;
    end get_sequence;

    procedure add_sequences(p_zip_file     in out nocopy blob,
                            p_object_name  in            varchar2 default null,
                            p_object_type  in            varchar2 default null)  is
    begin
        for cur in (select sequence_name, 'sequences/'||lower(sequence_name)||'.sql' filename
                      from user_sequences
                     where sequence_name not like 'ISEQ%'
                       and (    p_object_name is null
                             or (    upper(sequence_name) = upper(p_object_name)
                                 and p_object_type = 'SEQUENCES')) )
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_sequence(p_sequence_name   => cur.sequence_name)));
        end loop;
    end add_sequences;

    function get_view(p_view_name         in varchar2,
                      p_grant_with_object in boolean  default false)
                        return clob is
        l_script clob;
    begin
        -- special workaround to be able to grant on invalid views
        if p_grant_with_object then
            -- first create a dummy view
            l_script := 'create or replace force view '||lower(p_view_name)||' as '||chr(10)||
                        'select * from json_table(''{dummy:"a"}'', ''$'' columns(dummy varchar2(10) path ''$.dummy''));'||chr(10)||chr(10);

            -- gen grants
            l_script := concat(l_script, get_grants(upper(p_view_name)));

            -- grants will be kept when underlying object is recreated ...
        end if;

        l_script := concat(l_script, get_lowercase_ddl('VIEW', upper(p_view_name)));

        return l_script;
    end get_view;

    procedure add_views(p_zip_file           in out nocopy blob,
                        p_object_name        in            varchar2 default null,
                        p_object_type        in            varchar2 default null,
                        p_grant_with_object  in            boolean  default false) is
    begin
        for cur in (select view_name, 'views/'||lower(view_name)||'.sql' filename
                      from user_views
                     where (   p_object_name is null
                            or (     upper(view_name) = upper(p_object_name)
                                 and p_object_type = 'VIEWS')))
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_view(p_view_name         => cur.view_name,
                                                                    p_grant_with_object => p_grant_with_object)));
        end loop;
    end add_views;

    function get_mview(p_mview_name in varchar2)
                        return clob is
        l_script clob;
    begin
        l_script := get_lowercase_ddl('MATERIALIZED_VIEW', upper(p_mview_name));

        return l_script;
    end get_mview;

    procedure add_mviews(p_zip_file     in out nocopy blob,
                         p_object_name  in            varchar2 default null,
                         p_object_type  in            varchar2 default null) is
    begin
        for cur in (select mview_name, 'mviews/'||lower(mview_name)||'.sql' filename
                      from user_mviews
                     where (   p_object_name is null
                            or (     upper(mview_name) = upper(p_object_name)
                                 and p_object_type = 'MVIEWS')))
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_mview(p_mview_name   => cur.mview_name)));
        end loop;
    end add_mviews;

    function get_job(p_job_name in varchar2)
                        return clob is
        l_script clob;
    begin
        l_script := ltrim(dbms_metadata.get_ddl('PROCOBJ', upper(p_job_name)), c_exp_crlf||' ');

        return l_script;
    end get_job;

    procedure add_jobs(p_zip_file     in out nocopy blob,
                       p_object_name  in            varchar2 default null,
                       p_object_type  in            varchar2 default null) is
    begin
        for cur in (select job_name, 'jobs/'||lower(job_name)||'.sql' filename
                      from user_scheduler_jobs
                      where (   p_object_name is null
                            or (     upper(job_name) = upper(p_object_name)
                                 and p_object_type = 'JOBS')))
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_job(p_job_name   => cur.job_name)));
        end loop;
    end add_jobs;

    function get_synonym(p_synonym_name in varchar2,
                         p_owner        in varchar2)
                        return clob is
        l_script clob;
    begin
        l_script := to_lowercase('-- Exported with dbms_metadata.get_ddl' || chr(10) ||  ltrim(dbms_metadata.get_ddl('SYNONYM', upper(p_synonym_name), p_owner), c_exp_crlf||' '));

        return l_script;
    end get_synonym;

    procedure add_synonyms(p_zip_file     in out nocopy blob,
                           p_object_name  in            varchar2 default null,
                           p_object_type  in            varchar2 default null) is
    begin
        for cur in (select synonym_name,  owner, 'synonyms/public/'||lower(synonym_name)||'.sql' filename
                      from all_synonyms
                     where owner in 'public'
                       and table_owner = user
                       and (   p_object_name is null
                            or (     synonym_name = upper(p_object_name)
                                 and p_object_type = 'SYNONYMS'))
                    union
                    select synonym_name,  user, 'synonyms/private/'||lower(synonym_name)||'.sql' filename
                      from user_synonyms
                    where (   p_object_name is null
                            or (     synonym_name = upper(p_object_name)
                                 and p_object_type = 'SYNONYMS')) )
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_synonym(p_synonym_name   => cur.synonym_name,
                                                                       p_owner => cur.owner)));
        end loop;
    end add_synonyms;

    function get_policy(p_object_name in varchar2)
                        return clob is
        l_script clob;
    begin
        l_script := to_lowercase('-- Exported with dbms_metadata.get_dependent_ddl' || chr(10) ||  ltrim(dbms_metadata.get_dependent_ddl('RLS_POLICY', upper(p_object_name), user), c_exp_crlf||' '));

        return l_script;
    end get_policy;

    procedure add_policies(p_zip_file     in out nocopy blob,
                           p_object_name  in            varchar2 default null,
                           p_object_type  in            varchar2 default null) is
    begin
        for cur in (select policy_name, object_name, 'policies/'||lower(object_name)||'.sql' filename
                      from user_policies
                    where (   p_object_name is null
                            or (     object_name = upper(p_object_name)
                                 and p_object_type = 'POLICIES')))
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_policy(p_object_name   => cur.object_name)));
        end loop;
    end add_policies;

    function get_context(p_namespace in varchar2)
                        return clob is
        l_script clob;
    begin
        l_script := to_lowercase('-- Exported with dbms_metadata.get_ddl' || chr(10) ||  ltrim(dbms_metadata.get_ddl('CONTEXT', upper(p_namespace)), c_exp_crlf||' '));

        return l_script;
    end get_context;

    procedure add_contexts(p_zip_file     in out nocopy blob,
                           p_object_name  in            varchar2 default null,
                           p_object_type  in            varchar2 default null) is
    begin
        for cur in (select namespace, 'contexts/'||lower(namespace)||'.sql' filename
                      from all_context
                     where schema = user
                       and (   p_object_name is null
                            or (     namespace = upper(p_object_name)
                                 and p_object_type = 'CONTEXTS'))
                     union
                    select p_object_name, 'contexts/'||lower(p_object_name)||'.sql' filename
                      from dual
                     where p_object_name is not null
                       and p_object_type = 'CONTEXTS')
        loop
            exp_zip_add_file(p_zipped_blob => p_zip_file
                            ,p_name        => cur.filename
                            ,p_content     => clob_to_blob(get_context(p_namespace  => cur.namespace)));
        end loop;
    end add_contexts;

    procedure add_grants(p_zip_file           in out nocopy blob,
                         p_grant_with_object  in            boolean  default false) is
        l_content clob;
        l_grant_with_object varchar(1) := case when p_grant_with_object then 'Y' else 'N' end;
    begin
        l_content := 'Prompt Revoke all grants found in user_tab_privs_made'||chr(10)
                || 'begin'||chr(10)
                || '  for revoke_rec in (select privilege, table_name, grantee'||chr(10)
                || '                       from user_tab_privs_made'||chr(10)
                || '                      where ('''||l_grant_with_object||''' = ''N'' or type not in (''VIEW'', ''PACKAGE''))'||chr(10)
                || '                        and table_name != user -- not INHERIT PRIVILEGES'||chr(10)
                || '                      )'||chr(10)
                || '  loop'||chr(10)
                || '    dbms_output.put_line(''revoke '' || revoke_rec.privilege || '' on '' || revoke_rec.table_name || '' from '' || revoke_rec.grantee);'||chr(10)
                || '    execute immediate ''revoke '' || revoke_rec.privilege || '' on '' || revoke_rec.table_name || '' from '' || revoke_rec.grantee;'||chr(10)
                || '  end loop;'||chr(10)
                || 'end;'||chr(10)
                || '/'||chr(10)
                || ''||chr(10)
                || ''||chr(10)
                || 'Prompt Grants to all known objects';

        for cur in (select 'grant ' || privilege || ' on ' || table_name || ' to ' || grantee ||
                        case when grantable = 'YES' then ' with grant option;' else ';' end as grant_script
                      from user_tab_privs_made
                    where not exists (select 1 from user_recyclebin where object_name = table_name )
                      and table_name != user -- not INHERIT PRIVILEGES
                      and (l_grant_with_object = 'N' or type not in ('VIEW', 'PACKAGE'))
                    order by grantee, table_name)
        loop
            l_content := concat(l_content, chr(10) || cur.grant_script);
        end loop;
        l_content := concat(l_content, chr(10));


        exp_zip_add_file(p_zipped_blob => p_zip_file
                        ,p_name        => 'ddl/base/010_grants.sql'
                        ,p_content     => clob_to_blob(l_content));
    end add_grants;

    function get_schema_zip(p_folder             in varchar2 default null,
                            p_file_name          in varchar2 default null,
                            p_grant_with_object  in boolean default false)
                            return blob is
        l_zip_file    blob;
        l_object_name varchar2(250) := upper(substr(p_file_name, 1, instr(p_file_name, '.')-1));
        l_object_type varchar2(250) := upper(p_folder);
    begin

        -- init boolean to validate, that something was exported, later
        g_exp_objects_found := false;

        -- init global files array
        g_exp_files.delete;


        dbms_lob.createtemporary(l_zip_file, true);

        --
        if (l_object_type is null or l_object_type in ('TABLES', 'INDEXES/PRIMARIES', 'INDEXES/UNIQUES', 'INDEXES/DEFAULTS')) then
            add_indexes(p_zip_file     => l_zip_file,
                        p_object_name  => l_object_name,
                        p_object_type  => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('TABLES', 'CONSTRAINTS/PRIMARIES', 'CONSTRAINTS/FOREIGNS', 'CONSTRAINTS/CHECKS', 'CONSTRAINTS/UNIQUES')) then
            add_constraints(p_zip_file     => l_zip_file,
                            p_object_name  => l_object_name,
                            p_object_type  => l_object_type);
        end if;

        if (l_object_type is null or l_object_type = 'TABLES') then
            add_tables(p_zip_file   => l_zip_file,
                       p_table_name => l_object_name);
        end if;

        if (l_object_type is null or l_object_type in ('SOURCES/PACKAGES', 'SOURCES/TYPES', 'SOURCES/FUNCTIONS', 'SOURCES/PROCEDURES', 'SOURCES/TRIGGERS')) then
            add_sources(p_zip_file          => l_zip_file,
                        p_object_name       => l_object_name,
                        p_object_type       => l_object_type,
                        p_grant_with_object => p_grant_with_object);
        end if;

        if (l_object_type is null or l_object_type in ('TESTS/PACKAGES', 'TESTS/TYPES', 'TESTS/FUNCTIONS', 'TESTS/PROCEDURES')) then
            add_tests(p_zip_file      => l_zip_file,
                      p_object_name   => l_object_name,
                      p_object_type   => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('SEQUENCES')) then
            add_sequences(p_zip_file      => l_zip_file,
                          p_object_name   => l_object_name,
                          p_object_type   => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('VIEWS')) then
            add_views(p_zip_file          => l_zip_file,
                      p_object_name       => l_object_name,
                      p_object_type       => l_object_type,
                      p_grant_with_object => p_grant_with_object);
        end if;

        if (l_object_type is null or l_object_type in ('MVIEWS')) then
            add_mviews(p_zip_file      => l_zip_file,
                       p_object_name   => l_object_name,
                       p_object_type   => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('JOBS')) then
            add_jobs(p_zip_file      => l_zip_file,
                     p_object_name   => l_object_name,
                     p_object_type   => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('SYNONYMS/PUBLIC', 'SYNONYMS/PRIVATE')) then
            add_synonyms(p_zip_file      => l_zip_file,
                         p_object_name   => l_object_name,
                         p_object_type   => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('POLICIES')) then
            add_policies(p_zip_file      => l_zip_file,
                         p_object_name   => l_object_name,
                         p_object_type   => l_object_type);
        end if;

        if (l_object_type is null or l_object_type in ('CONTEXTS')) then
            add_contexts(p_zip_file      => l_zip_file,
                         p_object_name   => l_object_name,
                         p_object_type   => l_object_type);
        end if;

        if (l_object_type is null) then
            add_grants(p_zip_file           => l_zip_file,
                       p_grant_with_object  => p_grant_with_object);
        end if;

        if not g_exp_objects_found then
            raise_application_error(-20002, 'Nothing found to export');
        end if;

        apex_zip.finish(p_zipped_blob => l_zip_file);
        return l_zip_file;
    end get_schema_zip;

    procedure export_schema_rest(p_folder             in varchar2,
                                 p_file_name          in varchar2,
                                 p_grants_with_object in varchar2) is
        l_zip blob;
    begin
        if not check_client_token then
            return;
        end if;
        reset_logs;

        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'SQLTERMINATOR',        true);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'PRETTY',               true);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'STORAGE',              false);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'SEGMENT_ATTRIBUTES',   false);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'CONSTRAINTS',          true);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'REF_CONSTRAINTS',      true);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'CONSTRAINTS_AS_ALTER', true);
        dbms_metadata.set_transform_param(dbms_metadata.session_transform, 'EMIT_SCHEMA',          false);

        l_zip := get_schema_zip(p_folder            => p_folder,
                                p_file_name         => p_file_name,
                                p_grant_with_object => lower(nvl(p_grants_with_object, 'false')) = 'true');

        emit_zip_response(l_zip, lower(user) || '.zip');
    exception
        when others then
            emit_json_error_response;
    end export_schema_rest;

    -- #####################################################################
    -- ORDS REST module export
    -- #####################################################################

    procedure export_rest_module_rest(p_module_name in varchar2) is
        l_zip    blob;
        l_export clob;
    begin
        if not check_client_token then
            return;
        end if;
        reset_logs;

        -- dynamic call: ORDS_EXPORT availability differs between installations
        -- and a static reference would break package compilation
        begin
            execute immediate 'begin :l := ords_export.export_module(p_module_name => :m); end;'
                using out l_export, in p_module_name;
        exception
            when others then
                raise_application_error(-20004,
                    'ORDS module export failed or ORDS_EXPORT is not available for this schema: ' || sqlerrm);
        end;

        if l_export is null or dbms_lob.getlength(l_export) = 0 then
            raise_application_error(-20002, 'Nothing found to export (' || p_module_name || ')');
        end if;

        -- matches "prompt /" appended by the SQLNET based export
        l_export := l_export || chr(10) || '/' || chr(10);

        dbms_lob.createtemporary(l_zip, true);
        apex_zip.add_file(p_zipped_blob => l_zip,
                          p_file_name   => lower(p_module_name) || '.module.sql',
                          p_content     => clob_to_blob(l_export));
        apex_zip.finish(p_zipped_blob => l_zip);

        emit_zip_response(l_zip, lower(p_module_name) || '.zip');
    exception
        when others then
            emit_json_error_response;
    end export_rest_module_rest;

end;
/

-- =====================================================================
-- End File: rest_compile.pkb
-- =====================================================================


prompt >> Executing com.dbflow.deploy.module.sql
-- =====================================================================
-- Begin File: com.dbflow.deploy.module.sql
-- =====================================================================

-- Generated by SQLcl REST Data Services 24.4.4.0
-- Exported REST Definitions from ORDS Schema Version 25.3.1.r2891312
-- Schema: ATI   Date: Mon Mar 16 10:22:04 CET 2026
--
-- Header parameters are defined twice: in hyphen form (app-id, file-name, ...)
-- and in legacy underscore form (app_id, file_name, ...). Proxies like Akamai
-- or nginx drop request headers whose names contain underscores, so clients
-- should send the hyphen form; the handlers coalesce both bindings.
BEGIN
--   ORDS.ENABLE_SCHEMA(
--       p_enabled             => TRUE,
--       p_schema              => 'ATI',
--       p_url_mapping_type    => 'BASE_PATH',
--       p_url_mapping_pattern => 'ati',
--       p_auto_rest_auth      => FALSE);

  ORDS.DEFINE_MODULE(
      p_module_name    => 'com.dbflow.deploy',
      p_base_path      => '/dbflow/deploy/',
      p_items_per_page =>  25,
      p_status         => 'PUBLISHED',
      p_comments       => NULL);
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'compile',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'compile',
      p_method         => 'GET',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  -- health check including version/api_level for client capability detection
  rest_compile.get_info_rest;
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compile',
      p_method             => 'GET',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'compile',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'declare
    l_body_blob blob := :body;
    l_content_type varchar2(255) := :content_type;
    l_fname varchar2(4000) := coalesce(:fname_hy, :fname);
begin
  rest_compile.set_request_token(:dbflow_token, :current_user);
  rest_compile.run_payload_rest(p_request_name => l_fname,
                                p_payload      => l_body_blob,
                                p_content_type => l_content_type);
end;  '
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compile',
      p_method             => 'POST',
      p_name               => 'file-name',
      p_bind_variable_name => 'fname_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'reletive filename');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compile',
      p_method             => 'POST',
      p_name               => 'file_name',
      p_bind_variable_name => 'fname',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use file-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compile',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'impapp',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'impapp',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token, :current_user);
  rest_compile.import_app_rest( p_app_file_content   => :body_text,
                                p_to_workspace       => coalesce(:target_workspace_hy, :target_workspace),
                                p_to_schema          => coalesce(:target_schema_hy, :target_schema),
                                p_application_id     => coalesce(:target_app_id_hy, :target_app_id));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'target-app-id',
      p_bind_variable_name => 'target_app_id_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'ID of the new APP');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'target_app_id',
      p_bind_variable_name => 'target_app_id',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use target-app-id');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'target-schema',
      p_bind_variable_name => 'target_schema_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional, must be the module''s own schema (#131)');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'target_schema',
      p_bind_variable_name => 'target_schema',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use target-schema');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'target-workspace',
      p_bind_variable_name => 'target_workspace_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional, must be the module''s own workspace (#131)');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'target_workspace',
      p_bind_variable_name => 'target_workspace',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use target-workspace');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'impapp',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- compileschema: recompile all/invalid objects of the schema
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'compileschema',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'compileschema',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token, :current_user);
  rest_compile.compile_schema_rest(p_compile_all      => coalesce(:compile_all_hy, :compile_all),
                                   p_db_folder        => coalesce(:db_folder_hy, :db_folder),
                                   p_enable_warnings  => coalesce(:enable_warnings_hy, :enable_warnings),
                                   p_warning_string   => coalesce(:warning_string_hy, :warning_string),
                                   p_warning_excludes => coalesce(:warning_excludes_hy, :warning_excludes));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'compile-all',
      p_bind_variable_name => 'compile_all_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'TRUE compiles all objects, FALSE only invalid ones');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'compile_all',
      p_bind_variable_name => 'compile_all',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use compile-all');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'db-folder',
      p_bind_variable_name => 'db_folder_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'name of the db folder inside the workspace (default db)');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'db_folder',
      p_bind_variable_name => 'db_folder',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use db-folder');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'enable-warnings',
      p_bind_variable_name => 'enable_warnings_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional dbms_warning setting for this compile, without quotes, e.g. ENABLE:ALL,DISABLE:(5050,6009); other values get HTTP 400');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'enable_warnings',
      p_bind_variable_name => 'enable_warnings',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use enable-warnings');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'warning-string',
      p_bind_variable_name => 'warning_string_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'WARNING to report warnings, NIX to report errors only');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'warning_string',
      p_bind_variable_name => 'warning_string',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use warning-string');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'warning-excludes',
      p_bind_variable_name => 'warning_excludes_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'comma separated list of warning message numbers to exclude');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'warning_excludes',
      p_bind_variable_name => 'warning_excludes',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use warning-excludes');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'compileschema',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- expapp: APEX application export (split), responds with a ZIP
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expapp',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expapp',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  rest_compile.export_app_rest(p_app_id         => coalesce(:app_id_hy, :app_id),
                               p_export_options => coalesce(:export_options_hy, :export_options));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expapp',
      p_method             => 'POST',
      p_name               => 'app-id',
      p_bind_variable_name => 'app_id_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'ID or alias of the application to export');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expapp',
      p_method             => 'POST',
      p_name               => 'app_id',
      p_bind_variable_name => 'app_id',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use app-id');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expapp',
      p_method             => 'POST',
      p_name               => 'export-options',
      p_bind_variable_name => 'export_options_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'SQLcl style export flags, e.g. -skipExportDate -expOriginalIds');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expapp',
      p_method             => 'POST',
      p_name               => 'export_options',
      p_bind_variable_name => 'export_options',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use export-options');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expapp',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- expplugin: APEX plugin export (single component), responds with a ZIP
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expplugin',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expplugin',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  rest_compile.export_plugin_rest(p_app_id      => coalesce(:app_id_hy, :app_id),
                                  p_plugin_name => coalesce(:plugin_name_hy, :plugin_name));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expplugin',
      p_method             => 'POST',
      p_name               => 'app-id',
      p_bind_variable_name => 'app_id_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'ID or alias of the application');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expplugin',
      p_method             => 'POST',
      p_name               => 'app_id',
      p_bind_variable_name => 'app_id',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use app-id');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expplugin',
      p_method             => 'POST',
      p_name               => 'plugin-name',
      p_bind_variable_name => 'plugin_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'name of the plugin, e.g. DE.COMPANY.MYPLUGIN');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expplugin',
      p_method             => 'POST',
      p_name               => 'plugin_name',
      p_bind_variable_name => 'plugin_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use plugin-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expplugin',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- expstatics: APEX application static files, responds with a ZIP
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expstatics',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expstatics',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  rest_compile.export_static_files_rest(p_app_id    => coalesce(:app_id_hy, :app_id),
                                        p_file_name => coalesce(:file_name_hy, :file_name));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expstatics',
      p_method             => 'POST',
      p_name               => 'app-id',
      p_bind_variable_name => 'app_id_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'ID or alias of the application');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expstatics',
      p_method             => 'POST',
      p_name               => 'app_id',
      p_bind_variable_name => 'app_id',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use app-id');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expstatics',
      p_method             => 'POST',
      p_name               => 'file-name',
      p_bind_variable_name => 'file_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional: export only this static file');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expstatics',
      p_method             => 'POST',
      p_name               => 'file_name',
      p_bind_variable_name => 'file_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use file-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expstatics',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- exppluginfiles: APEX plugin files, responds with a ZIP
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'exppluginfiles',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'exppluginfiles',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  rest_compile.export_plugin_files_rest(p_app_id      => coalesce(:app_id_hy, :app_id),
                                        p_plugin_name => coalesce(:plugin_name_hy, :plugin_name),
                                        p_file_name   => coalesce(:file_name_hy, :file_name));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'app-id',
      p_bind_variable_name => 'app_id_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'ID or alias of the application');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'app_id',
      p_bind_variable_name => 'app_id',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use app-id');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'plugin-name',
      p_bind_variable_name => 'plugin_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'name of the plugin');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'plugin_name',
      p_bind_variable_name => 'plugin_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use plugin-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'file-name',
      p_bind_variable_name => 'file_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional: export only this plugin file');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'file_name',
      p_bind_variable_name => 'file_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use file-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exppluginfiles',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- rmstaticfile: remove an APEX static file, responds with JSON
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'rmstaticfile',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'rmstaticfile',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token, :current_user);
  rest_compile.remove_static_file_rest(p_app_id    => coalesce(:app_id_hy, :app_id),
                                       p_file_name => coalesce(:file_name_hy, :file_name),
                                       p_file_ext  => coalesce(:file_ext_hy, :file_ext));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'app-id',
      p_bind_variable_name => 'app_id_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'ID or alias of the application');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'app_id',
      p_bind_variable_name => 'app_id',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use app-id');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'file-name',
      p_bind_variable_name => 'file_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'name of the static file to remove');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'file_name',
      p_bind_variable_name => 'file_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use file-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'file-ext',
      p_bind_variable_name => 'file_ext_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'extension of the static file, e.g. js or css');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'file_ext',
      p_bind_variable_name => 'file_ext',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use file-ext');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'rmstaticfile',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- expschema: schema/object DDL export (dbms_metadata), responds with a ZIP
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expschema',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'expschema',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  rest_compile.export_schema_rest(p_folder             => :folder,
                                  p_file_name          => coalesce(:file_name_hy, :file_name),
                                  p_grants_with_object => coalesce(:grants_with_object_hy, :grants_with_object));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expschema',
      p_method             => 'POST',
      p_name               => 'folder',
      p_bind_variable_name => 'folder',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional: object type folder, e.g. tables or sources/packages');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expschema',
      p_method             => 'POST',
      p_name               => 'file-name',
      p_bind_variable_name => 'file_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'optional: object file name, e.g. my_table.sql');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expschema',
      p_method             => 'POST',
      p_name               => 'file_name',
      p_bind_variable_name => 'file_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use file-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expschema',
      p_method             => 'POST',
      p_name               => 'grants-with-object',
      p_bind_variable_name => 'grants_with_object_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'true to export grants next to views and sources');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expschema',
      p_method             => 'POST',
      p_name               => 'grants_with_object',
      p_bind_variable_name => 'grants_with_object',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use grants-with-object');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'expschema',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');

  -- ===================================================================
  -- exprest: ORDS REST module export, responds with a ZIP
  -- ===================================================================
  ORDS.DEFINE_TEMPLATE(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'exprest',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => NULL,
      p_comments       => NULL);
  ORDS.DEFINE_HANDLER(
      p_module_name    => 'com.dbflow.deploy',
      p_pattern        => 'exprest',
      p_method         => 'POST',
      p_source_type    => 'plsql/block',
      p_items_per_page =>  0,
      p_mimes_allowed  => '',
      p_comments       => NULL,
      p_source         =>
'begin
  rest_compile.set_request_token(:dbflow_token);
  rest_compile.export_rest_module_rest(p_module_name => coalesce(:module_name_hy, :module_name));
end;'
      );
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exprest',
      p_method             => 'POST',
      p_name               => 'module-name',
      p_bind_variable_name => 'module_name_hy',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'name of the ORDS module to export');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exprest',
      p_method             => 'POST',
      p_name               => 'module_name',
      p_bind_variable_name => 'module_name',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'deprecated: use module-name');
  ORDS.DEFINE_PARAMETER(
      p_module_name        => 'com.dbflow.deploy',
      p_pattern            => 'exprest',
      p_method             => 'POST',
      p_name               => 'x-dbflow-token',
      p_bind_variable_name => 'dbflow_token',
      p_source_type        => 'HEADER',
      p_param_type         => 'STRING',
      p_access_method      => 'IN',
      p_comments           => 'dbFlow client security token');


  COMMIT;
END;
/

-- =====================================================================
-- End File: com.dbflow.deploy.module.sql
-- =====================================================================


prompt >> Executing rest_compile_api_role.sql
-- =====================================================================
-- Begin File: rest_compile_api_role.sql
-- =====================================================================
-- safe to re-run (#75): the role is created only when it is missing
declare
    C_ROLE_NAME constant varchar2(100) := 'DBFLOW_REST_COMPILE_API_ROLE';
    l_exists    number;
begin
    select count(*)
      into l_exists
      from user_ords_roles
     where name = C_ROLE_NAME;

    -- Define role
    if l_exists = 0 then
        ords.create_role(
            p_role_name => C_ROLE_NAME
        );
        commit;
    end if;
end;
/

-- =====================================================================
-- End File: rest_compile_api_role.sql
-- =====================================================================


prompt >> Executing rest_compile_api_priv.sql
-- =====================================================================
-- Begin File: rest_compile_api_priv.sql
-- =====================================================================
declare
    l_roles_arr    owa.vc_arr;
    l_patterns_arr owa.vc_arr;
    l_modules_arr  owa.vc_arr;
begin
    l_roles_arr(1)    := 'DBFLOW_REST_COMPILE_API_ROLE';
    l_patterns_arr(1) := '/dbflow/deploy/*';
    -- bound to the module as well, so every handler of the module stays
    -- protected even if a pattern of it does not match (#133)
    l_modules_arr(1)  := 'com.dbflow.deploy';

    --  Define privilige and assign it to the role
    ords.define_privilege(
      p_privilege_name => 'DBFLOW_REST_COMPILE_API_PRIV',
      p_roles          => l_roles_arr,
      p_patterns       => l_patterns_arr,
      p_modules        => l_modules_arr,
      p_label          => 'dbFlow REST compile',
      p_description    => 'Allow using dbFlow REST compile endpoint'
    );
    commit;
end;
/
-- =====================================================================
-- End File: rest_compile_api_priv.sql
-- =====================================================================


prompt >> Executing rest_compile_api_client.sql
-- =====================================================================
-- Begin File: rest_compile_api_client.sql
-- =====================================================================
declare
  C_CLIENT_NAME   constant varchar2(100) := 'DBFLOW_REST_COMPILE_API_CLIENT';
  C_ROLE_NAME     constant varchar2(100) := 'DBFLOW_REST_COMPILE_API_ROLE';
  l_client_row    user_ords_clients%rowtype;
  l_exists        number;
  l_has_role      number;
  l_workspace     varchar2(200);
  l_basic_plain   varchar2(4000);
  l_basic_b64     varchar2(4000);
  C_PLACEHOLDER   constant varchar2(100) := 'https://<ords-host>/ords/';
  l_instance_url  varchar2(4000);
  l_ords_alias    varchar2(200);
  l_support_email varchar2(4000);
begin
  -- ORDS serves the module and the token endpoint under the schema's URL mapping pattern (alias), not the workspace
  begin
    select pattern
      into l_ords_alias
      from user_ords_schemas;
  exception
    when no_data_found then
      raise_application_error(-20000, 'Schema '||sys_context('USERENV', 'CURRENT_USER')
        ||' is not ORDS-enabled: REST-enable the schema first (ords.enable_schema), then run this script again.');
  end;

  -- outside APEX (SQLcl, SQL*Plus) there is no instance URL
  l_instance_url := apex_mail.get_instance_url;

  select workspace
    into l_workspace
    from apex_workspaces
   where rownum = 1;

  -- APEX user in SQL Workshop, schema user outside APEX (SQLcl, SQL*Plus).
  -- ORDS requires an email address: without an @ build one under the reserved TLD .invalid,
  -- with - for _ in the domain, as ORDS rejects underscores there
  l_support_email := coalesce(v('APP_USER'), user);
  if instr(l_support_email, '@') = 0 then
    l_support_email := lower(l_support_email) || '@' || replace(lower(l_workspace), '_', '-') || '.invalid';
  end if;

  select count(*)
    into l_exists
    from user_ords_clients
   where name = C_CLIENT_NAME;

  if l_exists = 0 then 
    oauth.create_client(
      p_name            => C_CLIENT_NAME,
      p_grant_type      => 'client_credentials',      
      p_description     => 'Internal API client to use with dbFlow',
      p_support_email   => l_support_email,
      p_privilege_names => 'DBFLOW_REST_COMPILE_API_PRIV'
    );

    commit;
  end if;

  -- on every run, not only for a new client (#75): a client that lost the role
  -- (e.g. ords.delete_role) gets it back, so this script is the way from token
  -- only mode back to OAuth mode
  select count(*)
    into l_has_role
    from user_ords_client_roles
   where client_name = C_CLIENT_NAME
     and role_name = C_ROLE_NAME;

  if l_has_role = 0 then
    oauth.grant_client_role(
      p_client_name => C_CLIENT_NAME,
      p_role_name   => C_ROLE_NAME
    );

    commit;
  end if;

  select *
    into l_client_row
    from user_ords_clients 
   where name = C_CLIENT_NAME; 

  l_basic_plain := l_client_row.client_id || ':' || l_client_row.client_secret;
  l_basic_b64 := utl_raw.cast_to_varchar2(
    utl_encode.base64_encode(
      utl_i18n.string_to_raw(l_basic_plain, 'AL32UTF8')
    )
  );
  l_basic_b64 := replace(replace(l_basic_b64, chr(10), ''), chr(13), '');

  dbms_output.put_line('# put the following lines into apply.env and modify URL if needed');
  if l_instance_url is null then
    l_instance_url := C_PLACEHOLDER;
    dbms_output.put_line('# instance URL could not be found outside APEX: replace '||C_PLACEHOLDER||' with your ORDS base URL');
  end if;
  dbms_output.put_line('REST_SQL_URL="'||l_instance_url||l_ords_alias||'/dbflow/deploy"');
  dbms_output.put_line('REST_OAUTH_TOKEN_URL="'||l_instance_url||l_ords_alias||'/oauth/token"');
  dbms_output.put_line('REST_OAUTH_BASIC_B64="'||l_basic_b64||'"');
  -- the token only on a first install, else a line that it is unchanged (docs/adr/0001)
  rest_compile.install_client_token;
  dbms_output.put_line('REST_USES_OAUTH=TRUE');
end;
/


-- =====================================================================
-- End File: rest_compile_api_client.sql
-- =====================================================================


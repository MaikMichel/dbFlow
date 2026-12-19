prompt --application/set_environment
set define off verify off feedback off
whenever sqlerror exit sql.sqlcode rollback
--------------------------------------------------------------------------------
--
-- Oracle APEX export file (hand-written minimal fixture of the dbFlow test
-- harness, tests/fixtures; tokens are replaced by tests/lib/fixture.sh).
-- Component ids are wwv_flow_imp.id(<APP_ID>00<n>): ids are unique across
-- the instance, the test cases share one DB, and the import adds no offset
-- when the target app id is the exported one.
--
-- NOTE: Calls to apex_application_install override the defaults below.
--
--------------------------------------------------------------------------------
begin
wwv_flow_imp.import_begin (
 p_version_yyyy_mm_dd=>'2024.11.30'
,p_release=>'24.2.1'
,p_default_workspace_id=>1000000000000001
,p_default_application_id=>__APPID__
,p_default_id_offset=>0
,p_default_owner=>'__APP__'
);
end;
/

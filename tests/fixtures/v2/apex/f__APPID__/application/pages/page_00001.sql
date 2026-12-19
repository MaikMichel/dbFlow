prompt --application/pages/page_00001
begin
--   Manifest
--     PAGE: 00001
--   Manifest End
wwv_flow_imp.component_begin (
 p_version_yyyy_mm_dd=>'2024.11.30'
,p_release=>'24.2.1'
,p_default_workspace_id=>1000000000000001
,p_default_application_id=>__APPID__
,p_default_id_offset=>0
,p_default_owner=>'__APP__'
);
wwv_flow_imp_page.create_page(
 p_id=>1
,p_name=>'Items with notes'
,p_alias=>'HOME'
,p_step_title=>'Items with notes'
,p_autocomplete_on_off=>'OFF'
,p_page_template_options=>'#DEFAULT#'
,p_protection_level=>'C'
,p_page_component_map=>'11'
);
wwv_flow_imp_page.create_page_plug(
 p_id=>wwv_flow_imp.id(__APPID__001200)
,p_plug_name=>'Items'
,p_region_template_options=>'#DEFAULT#'
,p_plug_display_sequence=>10
,p_plug_display_point=>'BODY'
,p_plug_source=>'Number of items: &P1_ITEM_COUNT., note of A: &P1_NOTE_A.'
,p_attributes=>wwv_flow_t_plugin_attributes(wwv_flow_t_varchar2(
  'expand_shortcuts', 'N',
  'output_as', 'HTML')).to_clob
);
wwv_flow_imp_page.create_page_item(
 p_id=>wwv_flow_imp.id(__APPID__001300)
,p_name=>'P1_ITEM_COUNT'
,p_item_sequence=>10
,p_item_plug_id=>wwv_flow_imp.id(__APPID__001200)
,p_display_as=>'NATIVE_HIDDEN'
,p_attributes=>wwv_flow_t_plugin_attributes(wwv_flow_t_varchar2(
  'value_protected', 'Y')).to_clob
);
wwv_flow_imp_page.create_page_item(
 p_id=>wwv_flow_imp.id(__APPID__001310)
,p_name=>'P1_NOTE_A'
,p_item_sequence=>20
,p_item_plug_id=>wwv_flow_imp.id(__APPID__001200)
,p_display_as=>'NATIVE_HIDDEN'
,p_attributes=>wwv_flow_t_plugin_attributes(wwv_flow_t_varchar2(
  'value_protected', 'Y')).to_clob
);
wwv_flow_imp_page.create_page_process(
 p_id=>wwv_flow_imp.id(__APPID__001400)
,p_process_sequence=>10
,p_process_point=>'BEFORE_HEADER'
,p_process_type=>'NATIVE_PLSQL'
,p_process_name=>'Count items'
,p_process_sql_clob=>wwv_flow_string.join(wwv_flow_t_varchar2(
':P1_ITEM_COUNT := __LOGIC__.pkg_item.item_count;',
':P1_NOTE_A     := __LOGIC__.pkg_item.item_note(''A'');'))
,p_process_clob_language=>'PLSQL'
,p_internal_uid=>__APPID__001400
);
wwv_flow_imp.component_end;
end;
/

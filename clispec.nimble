# The version is written here as a literal, not read from version.txt:
# Nimble evaluates this file from its own working directory, and again in
# the installed copy of the package, which holds only `src/` and this file.
# `just bump-version` writes both; test_suite_lists_agree checks they agree.
version       = "0.1.0"
author        = "Metacraft Labs"
description   = "Declarative command-line descriptions for Nim: a typed CLI model, the cli: language that builds it, and the typed configuration object, parser and help generated from it."
license       = "Apache-2.0"
srcDir        = "src"
skipDirs      = @["tests"]

# Clispec's core (`import clispec` and every module it re-exports) needs
# nothing but the standard library. The opt-in module `clispec/program_note`,
# which writes the Executable Protocol Note of a program whose own command
# line is a clispec description, needs nim-exec-protocols, whose reader the
# tests also use; it is required here because Nimble has no optional
# dependencies and the package ships that module.
# Inside this checkout `config.nims` also finds it beside this one or
# through `CLISPEC_EXEC_PROTOCOLS_PATH`, as the Justfile and the dev shell
# do. One test also builds programs with nim-entrypoints, which it finds
# itself (`CLISPEC_ENTRYPOINTS_PATH`). Configuration files (and the
# serialization libraries that read them) are confutils', which is
# instantiated over a clispec description.
requires "nim >= 2.0.0"
requires "https://github.com/metacraft-labs/nim-exec-protocols >= 0.1.0"

task test, "Run the test suite":
  for t in ["test_dsl_model", "test_extension", "test_cs_m2_model_round_trip",
            "test_cs_m2_invalid_declarations_fail_to_compile",
            "test_cs_m3_parser_accepts_declared_forms",
            "test_cs_m3_parser_error_taxonomy",
            "test_cs_m3_errors_hide_url_logins",
            "test_usage_error_escapes_control_characters",
            "test_cs_m3_help_matches_model", "test_readme_examples",
            "test_cs_m4b_convention_conversion",
            "test_cs_m4b_per_source_convention",
            "test_cs_m4b_override_precedence",
            "test_cs_m5_engine_completes_every_level",
            "test_cs_m5_internal_parameters_work_unlisted",
            "test_cs_m9_clispec_has_no_serialization_dependency",
            "test_cs_m10_help_layout", "test_cs_m10_parse_compat_rules",
            "test_cs_m10_confutils_compat_record",
            "test_cs_m10_command_word_rules",
            "test_cs_m10_dash_and_letter_rules",
            "test_cs_m5b_help_matches_design",
            "test_cs_m5b_no_color_and_not_a_terminal",
            "test_cs_m5c_colour_detection",
            "test_cs_m5c_styled_goldens",
            "test_cs_m5c_compile_time_knobs_shrink",
            "test_type_check_nodes_carry_written_position",
            "test_cs_m6_after_separator",
            "test_tiered_grouped_subcommand_help",
            "test_retired_spellings",
            "test_cs_m6_render_argv",
            "test_cs_m6b_config_check",
            "test_cs_m6_splice_unbound",
            "test_cs_m7_completion_install_locations",
            "test_cs_m8d_completion_register",
            "test_completion_register_writes_the_checked_file",
            "test_completion_register_through_the_public_api",
            "test_cs_m8d_command_hand_back",
            "test_cs_m14_r12_program_note",
            "test_exported_load_from_another_module",
            "test_program_carries_no_source_location",
            "test_run_time_types_have_no_location_fields",
            "test_suite_lists_agree"]:
    exec "nim c -r --hints:off tests/" & t & ".nim"

task e2e, "Run the end-to-end tests (real shells in a pseudo-terminal)":
  for t in ["e2e_cs_m5_real_shell_completion",
            "e2e_cs_m8d_shell_hand_back"]:
    exec "nim c -r --hints:off tests/" & t & ".nim"

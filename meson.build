project('ilia',
  ['c','vala'],
  version: '0.19',
  default_options: [
    'buildtype=release',
    'b_ndebug=if-release'
  ])

add_global_arguments('-DGETTEXT_PACKAGE="ilia"',language: 'c')

# Only for the code that uses GTK: the program itself does not load the toolkit
ilia_vala_args = ['--pkg', 'GtkLayerShell-0.1']
add_project_arguments(['--pkg', 'posix'], language: 'vala')

find_program ('glib-compile-schemas')
gio_unix_2_0_dep = dependency('gio-unix-2.0')
json_glib_1_0_dep = dependency('json-glib-1.0')
gmodule_2_0_dep = dependency('gmodule-2.0')
# The SPARQL library (tinysparql, formerly tracker-sparql) is loaded at run time, see
# src/tracker/SparqlLibrary.vala. If its pkg-config file is present, the library directory
# is used as the first place to look (needed where libraries are not on the default path).
sparql_dep = dependency('tinysparql-3.0', required: false)
if not sparql_dep.found()
    sparql_dep = dependency('tracker-sparql-3.0', required: false)
endif
sparql_libdir = ''
if sparql_dep.found()
    sparql_libdir = sparql_dep.get_variable(pkgconfig: 'libdir', default_value: '')
endif
# The calculator page works out its values with libqalculate, a C++ library, in a helper program
qalculate_dep = dependency('libqalculate', required: get_option('calculator'))
with_calculator = qalculate_dep.found() and add_languages('cpp', native: false, required: get_option('calculator'))
if with_calculator
    add_project_arguments(['--define=WITH_CALCULATOR'], language: 'vala')
endif
atk_dep = dependency('atk')
cairo_gobject_dep = dependency('cairo-gobject')
gdk_3_0_dep = dependency('gdk-3.0')
gdk_pixbuf_2_0_dep = dependency('gdk-pixbuf-2.0')
gee_0_8_dep = dependency('gee-0.8')
gio_2_0_dep = dependency('gio-2.0')
glib_2_0_dep = dependency('glib-2.0')
gobject_2_0_dep = dependency('gobject-2.0')
gtk_3_0_dep = dependency('gtk+-3.0')
gtk_layer_shell_dep = meson.get_compiler('c').find_library('gtk-layer-shell', required: false)
pango_dep = dependency('pango')
x11_dep = dependency('x11')
gdk_x11_dep = dependency('gdk-x11-3.0')
# XTEST, to pass keys ilia does not use on to the programs that grab them
xtst_dep = dependency('xtst')

meson.add_install_script(join_paths(meson.current_source_dir(),'meson_scripts','install_data.sh'),join_paths(get_option('prefix'),get_option('datadir'),'ilia'),join_paths(meson.current_source_dir(),'data/local','','*'))

meson.add_install_script(join_paths(meson.current_source_dir(),'meson_scripts','install_data.sh'),join_paths(get_option('prefix'),get_option('datadir'),'doc','ilia'),join_paths(meson.current_source_dir(),'doc','','*'))

install_data('data/org.regolith-linux.ilia.gschema.xml', install_dir: join_paths(get_option('prefix'),get_option('datadir'), 'glib-2.0', 'schemas'))
meson.add_install_script('meson_scripts/install_schemas.sh')

subdir('src')
subdir('test')

uncrustify = find_program('uncrustify', required : false)
if uncrustify.found()
    run_target('fixstyle',
        command : [
            'meson_scripts/uncrustify.sh',
        ],
    )
endif # uncrustify
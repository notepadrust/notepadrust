//! The bridge to the notepadrust-syntax lexical analysis engine.
//!
//! The application consumes the first-party engine through this module:
//! the engine's lexers run directly over the first-party editing
//! engine's document through Syntax's Edit adapter — text, styles, line
//! states, and fold levels all live in the engine document, so a lexing
//! pass copies nothing. The language configurations for every language
//! the engine serves — the catalogue lexer it runs, the word lists its
//! slots take, and the lexer properties its configuration sets — and a
//! whole-document pass that turns the engine's style bytes into styled
//! runs tagged with semantic style names the editor resolves through
//! its theme complete the bridge.
//!
//! The word lists are authored from each language's own reference
//! material (its specification and standard-library documentation): the
//! keywords, types, and built-ins the language actually defines. A
//! language is only served when its lexer's style metadata carries the
//! semantic tags the theme resolves — a lexer without them would render
//! everything plain — so the served set grows as the engine's style
//! metadata does. The first-party lexers (dockerfile, hcl, swift,
//! kotlin, groovy) ship their own word-list defaults.

use std::ops::Range;

use notepadrust_edit::Document as EngineDocument;
use notepadrust_syntax::edit_adapter::EditDocument;
use notepadrust_syntax::{catalogue, create_lexer};

/// The Rust language's primary keywords, from the language reference.
const RUST_KEYWORDS: &str = "as async await break const continue crate dyn else enum extern \
                             false fn for if impl in let loop match mod move mut pub ref return \
                             self static struct super trait true type union unsafe use where while";
/// The Rust language's built-in types, from the language reference.
const RUST_TYPES: &str = "bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 \
                         usize";
/// The Rust language's self types, the lexer's third keyword slot.
const RUST_SELF_TYPES: &str = "Self";

/// The Python language's keywords, from the language reference.
const PYTHON_KEYWORDS: &str = "False None True and as assert async await break class continue def \
                              del elif else except finally for from global if import in is \
                              lambda nonlocal not or pass raise return try while with yield";

/// The C++ language's keywords, from the language reference.
const CPP_KEYWORDS: &str = "alignas alignof and and_eq asm auto bitand bitor bool break case catch \
                            char char8_t char16_t char32_t class compl concept const consteval \
                            constexpr constinit const_cast continue co_await co_return co_yield \
                            decltype default delete do double dynamic_cast else enum explicit \
                            export extern false float for friend goto if inline int long mutable \
                            namespace new noexcept not not_eq nullptr operator or or_eq private \
                            protected public register reinterpret_cast requires return short \
                            signed sizeof static static_assert static_cast struct switch \
                            template this thread_local throw true try typedef typeid typename \
                            union unsigned using virtual void volatile wchar_t while xor xor_eq";

/// The JavaScript language's keywords, from the language reference.
const JAVASCRIPT_KEYWORDS: &str = "async await break case catch class const continue debugger \
                                   default delete do else export extends false finally for \
                                   function if import in instanceof let new null of return static \
                                   super switch this throw true try typeof var void while with";

/// The TypeScript language's keywords and reserved words, from the
/// language reference.
const TYPESCRIPT_KEYWORDS: &str = "abstract any as asserts async await boolean break case catch \
                                   class const constructor continue declare default delete do \
                                   else enum export extends false finally for from function get \
                                   if implements import in infer instanceof interface is keyof \
                                   let module namespace never new null number of private \
                                   protected public readonly return satisfies set static string \
                                   super switch symbol this throw true try type typeof undefined \
                                   unknown var void while with yield";

/// The Java language's keywords and literals, from the Java SE
/// specification.
const JAVA_KEYWORDS: &str = "abstract assert boolean break byte case catch char class const \
                             continue default do double else enum extends final finally float \
                             for goto if implements import instanceof int interface long native \
                             new package private protected public return short static strictfp \
                             super switch synchronized this throw throws transient try void \
                             volatile while true false null";

/// The C# language's reserved keywords plus the common contextual
/// keywords, from the C# language specification.
const CSHARP_KEYWORDS: &str = "abstract as base bool break byte case catch char checked class \
                               const continue decimal default delegate do double else enum event \
                               explicit extern false finally fixed float for foreach goto if \
                               implicit in int interface internal is lock long namespace new null \
                               object operator out override params private protected public \
                               readonly ref return sbyte sealed short sizeof stackalloc static \
                               string struct switch this throw true try typeof uint ulong \
                               unchecked unsafe ushort using virtual void volatile while async \
                               await var yield value partial get set when";

/// The Go language's keywords, literals, and predeclared identifiers,
/// from the Go language specification.
const GO_KEYWORDS: &str = "break case chan const continue default defer else fallthrough for \
                           func go goto if import interface map package range return select \
                           struct switch type var true false nil iota any bool byte comparable \
                           complex64 complex128 error float32 float64 int int8 int16 int32 int64 \
                           rune string uint uint8 uint16 uint32 uint64 uintptr append cap close \
                           complex copy delete imag len make new panic print println real recover";

/// The HTML standard's elements and attributes together — the
/// hypertext lexer's first word list covers both, lowercased by the
/// lexer itself — from the HTML Living Standard's element and attribute
/// indexes.
const HTML_ELEMENTS_AND_ATTRIBUTES: &str = "a abbr address area article aside audio b base bdi \
    bdo blockquote body br button canvas caption cite code col colgroup data datalist dd del \
    details dfn dialog div dl dt em embed fieldset figcaption figure footer form h1 h2 h3 h4 h5 \
    h6 head header hgroup hr html i iframe img input ins kbd label legend li link main map mark \
    menu meta meter nav noscript object ol optgroup option output p param picture pre progress \
    q rp rt ruby s samp script search section select slot small source span strong style sub \
    summary sup table tbody td template textarea tfoot th thead time title tr track u ul var \
    video wbr accept accept-charset accesskey action allow alt as async autocomplete autofocus \
    autoplay challenge charset checked cite class color cols colspan content contenteditable \
    controls coords crossorigin data datetime decoding default defer dir dirname disabled \
    download draggable enctype enterkeyhint for form formaction formenctype formmethod \
    formnovalidate formtarget headers height hidden high href hreflang http-equiv id imagesizes \
    imagesrcset integrity inert inputmode is ismap kind label lang list loading loop low max \
    maxlength media method min minlength multiple muted name nomodule nonce novalidate open \
    optimum pattern ping placeholder playsinline popover popovertarget popovertargetaction \
    poster preload readonly referrerpolicy rel required reversed role rows rowspan sandbox \
    scope selected shape size sizes span spellcheck src srcdoc srclang srcset start step style \
    tabindex target title translate type usemap value width wrap";

/// The PHP language's keywords, from the PHP language reference.
const PHP_KEYWORDS: &str = "abstract and array as break callable case catch class clone const \
                            continue declare default do echo else elseif empty enddeclare endfor \
                            endforeach endif endswitch endwhile enum extends final finally fn \
                            for foreach function global goto if implements include include_once \
                            instanceof insteadof interface isset list match namespace new or \
                            print private protected public readonly require require_once return \
                            static switch throw trait try unset use var while xor yield true \
                            false null int float bool string object mixed never void self \
                            parent";

/// The Ruby language's keywords, from the Ruby language reference.
const RUBY_KEYWORDS: &str = "BEGIN END alias and begin break case class def defined? do else \
                            elsif end ensure false for if in module next nil not or redo rescue \
                            retry return self super then true undef unless until when while \
                            yield __FILE__ __LINE__ __method__";

/// The Perl language's reserved words plus the core built-in functions,
/// from the Perl language reference and perlfunc.
const PERL_KEYWORDS: &str = "__DATA__ __END__ __FILE__ __LINE__ __PACKAGE__ __SUB__ and cmp do \
    else elsif eq exp for foreach ge gt if last le local lt my ne next no not or our package \
    redo ref require return sub unless until use while xor abs atan2 binmode bless chdir chmod \
    chomp chop chown chr close closedir cos crypt dbmclose dbmopen defined delete die dump each \
    endgrent endhostent endnetent endprotoent endpwent endservent eof exec exists exit fcntl \
    fileno flock fork getc getgrent getgrgid getgrnam gethostbyaddr gethostbyname getlogin \
    getnetbyaddr getnetbyname getpeername getpgrp getppid getpriority getprotobyname \
    getprotobynumber getpwent getpwnam getpwuid getservbyname getservbyport getsockname \
    getsockopt glob gmtime grep hex index int ioctl join keys kill lc lcfirst length link \
    listen localtime log lstat map mkdir msgctl msgget msgrcv msgsnd oct open ord pack pipe pop \
    pos print printf push quotemeta rand read readdir readline readlink readpipe recv rename \
    reset reverse rewinddir rindex rmdir scalar seek seekdir select semctl semget semop send \
    setgrent sethostent setnetent setpgrp setpriority setprotoent setpwent setservent setsockopt \
    shift shmctl shmget shmread shmwrite shutdown sin sleep socket socketpair sort splice split \
    sprintf sqrt srand stat study substr symlink syscall sysopen sysread sysseek system syswrite \
    tell telldir tied time times truncate uc ucfirst umask undef unlink unpack unshift untie \
    utime values vec wait waitpid wantarray warn write";

/// The Bash shell's reserved words, from the Bash reference manual.
const BASH_KEYWORDS: &str = "! case coproc do done elif else esac fi for function if in select \
                             then time until while { } [[ ]]";

/// The Windows batch language's internal commands, from the Windows
/// command reference.
const BATCH_INTERNAL: &str = "assoc break call cd chcp chdir cls color copy ctty date del dir \
                              dpath echo endlocal erase exit for ftype goto if md mkdir move \
                              path pause popd prompt pushd rd rem ren rename rmdir set setlocal \
                              shift start time title type ver verify vol";

/// The Lua language's keywords, from the Lua reference manual.
const LUA_KEYWORDS: &str = "and break do else elseif end false for function goto if in local nil \
                            not or repeat return then true until while";

/// The Visual Basic language's keywords, from the VB language reference
/// (the lexer is case-insensitive).
const VB_KEYWORDS: &str = "AddHandler AddressOf Alias And AndAlso As Boolean ByRef ByVal Call \
    Case Catch CBool CByte CChar CDate CDec CDbl CInt CLng CObj CSByte CShort CSng CStr CType \
    CUInt CULng CUShort Char Class Const Continue Date Decimal Declare Default Delegate Dim \
    DirectCast Do Double Each Else ElseIf End Enum Erase Error Event Exit False Finally For \
    Friend Function Get GetType GetXMLNamespace Global GoTo Handles If Implements Imports In \
    Inherits Integer Interface Is IsNot Let Lib Like Long Loop Me Mod Module MustInherit \
    MustOverride MyBase MyClass Namespace New Next Not Nothing NotInheritable NotOverridable \
    Object Of On Operator Option Optional Or OrElse Overloads Overridable Overrides ParamArray \
    Partial Private Property Protected Public RaiseEvent ReadOnly ReDim REM RemoveHandler \
    Resume Return Select Set Shadows Shared Short Single Static Step Stop String Structure Sub \
    SyncLock Then Throw To True Try TryCast TypeOf Until Using When While Widening With \
    WithEvents WriteOnly Xor";

/// The Pascal language's keywords, from the ISO 7185 standard and the
/// modern Object Pascal dialects.
const PASCAL_KEYWORDS: &str = "and array as asm begin case class const constructor destructor \
                               dispinterface div do downto else end except exports file \
                               finalization finally for function goto if implementation in \
                               inherited initialization inline interface is label library mod \
                               nil not object of on operator or out packed procedure program \
                               property raise record repeat resourcestring set shl shr string \
                               then threadvar to try type unit until uses var while with xor";

/// The Erlang language's reserved words, from the Erlang reference
/// manual.
const ERLANG_KEYWORDS: &str = "after and andalso band begin bnot bor bsl bsr bxor case catch \
                               cond div end fun if let maybe not of orelse receive rem try \
                               when xor else";
/// The Erlang runtime's built-in functions in common use, from the
/// Erlang documentation's BIF index.
const ERLANG_BIFS: &str = "abs apply atom_to_binary atom_to_list binary_part binary_to_atom \
    binary_to_integer binary_to_list bit_size byte_size ceil check_process_code date \
    delete_module demonitor element erase error exit float float_to_binary float_to_list floor \
    garbage_collect get get_keys group_leader halt hd integer_to_binary integer_to_list is_alive \
    is_atom is_binary is_bitstring is_boolean is_float is_function is_integer is_list is_map \
    is_number is_pid is_port is_process_alive is_record is_reference is_tuple length link \
    list_to_atom list_to_binary list_to_float list_to_integer list_to_pid list_to_tuple \
    load_module make_ref map_size max min module_loaded monitor monitor_node node nodes open_port \
    pid_to_list port_close port_command port_connect port_control preloaded process_flag \
    process_info put register registered round self setelement size spawn spawn_link \
    spawn_monitor spawn_opt split_binary statistics term_to_binary throw time tl trunc tuple_size \
    tuple_to_list unlink unregister whereis";

/// The D language's keywords, from the D language specification.
const D_KEYWORDS: &str = "abstract alias align asm assert auto body break byte case cast catch \
                          cdouble cent cfloat char class const continue cref dchar debug default \
                          delegate delete deprecated do double else enum export extern false \
                          final finally float foreach foreach_reverse function goto idouble if \
                          ifloat import in inout int interface invariant ireal is lazy long \
                          mixin module new nothrow null out override package pragma private \
                          protected public real ref return scope shared short static struct \
                          super switch synchronized template this throw true try typedef typeid \
                          typeof ubyte ucent uint ulong union unittest ushort version void \
                          volatile wchar while with __gshared __thread __traits __vector";

/// The Julia language's keywords, from the Julia documentation's
/// keyword reference.
const JULIA_KEYWORDS: &str = "baremodule begin break catch const continue do else elseif end \
                              export false finally for function global if import in let local \
                              macro module mutable primitive quote return struct true try type \
                              using where while";

/// The Nim language's keywords, from the Nim manual.
const NIM_KEYWORDS: &str = "addr and as asm bind block break case cast concept const continue \
                            converter defer discard distinct div do elif else end enum except \
                            export finally for from func if import include interface is isnot \
                            iterator let macro method mixin mod nil not notin object of or out \
                            proc ptr raise ref return shl shr static template try tuple type \
                            using var when while xor yield";

/// The GDScript language's keywords, from the GDScript documentation's
/// reference.
const GDSCRIPT_KEYWORDS: &str = "and as assert await break breakpoint class class_name const \
                                 continue elif else enum extends for func if in is match not or \
                                 pass preload return self signal static super trait var while \
                                 yield";

/// The Smalltalk language's special selectors, from the Smalltalk-80
/// specification's standard protocol. Keyword selectors carry their
/// trailing colon — the lexer appends it to the identifier before the
/// word-list match.
const SMALLTALK_SELECTORS: &str = "ifTrue: ifFalse: whileTrue: whileFalse: and: or: detect: \
                                   ifEmpty: new value yourself size copy first last isNil \
                                   notNil printString storeString become";

/// GNU make's directives, from the GNU make manual.
const MAKEFILE_DIRECTIVES: &str = "define else endef endif export ifeq ifdef ifneq ifndef \
                                   include -include sinclude override unexport vpath";

/// NSIS's instructions, from the NSIS user manual's command reference.
const NSIS_FUNCTIONS: &str = "Abort AddBrandingImage AddSize AllowRootDirInstall AllowSkipFiles \
    AutoCloseWindow BGFont BGGradient BrandingText BringToFront Call CallInstDLL Caption \
    ClearErrors CompletedText ComponentText CopyFiles CRCCheck CreateDirectory CreateFont \
    CreateShortCut Delete DeleteINISec DeleteINIKey DeleteRegKey DeleteRegValue DetailPrint \
    DetailsButtonText DirText DirVar DirVerify EnableWindow EnumRegKey EnumRegValue Exec \
    ExecShell ExecShellWait ExecWait Exch ExpandEnvStrings File FileBufSize FileClose \
    FileErrorText FileOpen FileRead FileReadByte FileReadUTF16LE FileReadWord FileSeek FileWrite \
    FileWriteByte FileWriteUTF16LE FileWriteWord FindClose FindFirst FindNext FindWindow FlushINI \
    Function FunctionEnd GetCurInstType GetCurrentAddress GetDlgItem GetDLLVersion \
    GetDLLVersionLocal GetErrorLevel GetExitCode GetFileTime GetFileTimeLocal GetFullPathName \
    GetFunctionAddress GetInstDirError GetLabelAddress GetTempFileName Goto HideWindow Icon \
    IfAbort IfErrors IfFileExists IfRebootFlag IfSilent InitPluginsDir InstallButtonText \
    InstallColors InstallDir InstallDirRegKey InstProgressFlags InstType InstTypeGetText \
    InstTypeSetText IntCmp IntCmpU IntFmt IntOp IsWindow LangString LicenseBkColor LicenseData \
    LicenseForceSelection LicenseLangString LicenseText LoadLanguageFile LogSet LogText MessageBox \
    MiscButtonText Name Nop OutFile Page PageCallbacks Pop Push Quit ReadEnvStr ReadINIStr \
    ReadRegDWORD ReadRegStr Reboot RegDLL Rename ReserveFile Return RMDir SearchPath Section \
    SectionEnd SectionGetFlags SectionGetInstTypes SectionGetSize SectionGetText SectionIn \
    SectionSetFlags SectionSetInstTypes SectionSetSize SectionSetText SendMessage SetAutoClose \
    SetBrandingImage SetCompress SetCompressor SetCompressorDictSize SetCtlColors SetCurInstType \
    SetDatablockOptimize SetDateSave SetDetailsPrint SetDetailsView SetErrorLevel SetErrors \
    SetFileAttributes SetFont SetOutPath SetOverwrite SetPluginUnload SetRebootFlag \
    SetShellVarContext SetSilent ShowInstDetails ShowUninstDetails ShowWindow SilentInstall \
    SilentUnInstall Sleep SpaceTexts StrCmp StrCmpS StrCpy StrLen SubCaption Target \
    UninstallButtonText UninstallCaption UninstallIcon UninstallSubCaption UninstallText \
    UninstPage UnRegDLL Var VIAddVersionKey VIFileVersion VIProductVersion WindowIcon WriteINIStr \
    WriteRegBin WriteRegDWORD WriteRegStr WriteUninstaller XPStyle";

/// A language the first-party engine serves: the lexer's catalogue
/// name, the word lists its slots take, and the lexer properties its
/// configuration sets. Every field is static data, so the configuration
/// copies freely between threads and highlighter instances.
#[derive(Clone, Copy)]
pub struct LexLanguage {
    /// The lexer's name in the engine's catalogue.
    pub lexer: &'static str,
    /// The word lists, one space-separated list per slot from slot 0.
    pub word_lists: &'static [&'static str],
    /// The lexer properties, applied as (name, value) pairs.
    pub props: &'static [(&'static str, &'static str)],
}

/// Folding on, the one property every served language wants.
const FOLD_ON: [(&str, &str); 1] = [("fold", "1")];
/// Folding on plus comment folding.
const FOLD_AND_COMMENT: [(&str, &str); 2] = [("fold", "1"), ("fold.comment", "1")];
/// Folding on plus the hypertext lexer's own comment folding.
const FOLD_AND_HTML_COMMENT: [(&str, &str); 2] = [("fold", "1"), ("fold.hypertext.comment", "1")];

/// One row of the served-language table: the highlighter name the
/// application knows the language by, and the engine configuration it
/// runs.
struct ServedLanguage {
    /// The application-facing language name (the Language menu's key).
    name: &'static str,
    /// The engine configuration for the language.
    config: LexLanguage,
}

/// Builds the served-language table and its parallel names array from
/// one list of rows, so the two can never drift apart.
macro_rules! served_languages {
    ($(($name:literal, $lexer:literal, [$($words:expr),*], $props:expr)),* $(,)?) => {
        /// Every language the first-party engine serves.
        static SERVED_LANGUAGES: &[ServedLanguage] = &[
            $(ServedLanguage {
                name: $name,
                config: LexLanguage {
                    lexer: $lexer,
                    word_lists: &[$($words),*],
                    props: $props,
                },
            }),*
        ];
        /// The served languages' names, in table order.
        static SERVED_LANGUAGE_NAMES: &[&str] = &[$($name),*];
    };
}

served_languages! {
    ("rust", "rust", [RUST_KEYWORDS, RUST_TYPES, RUST_SELF_TYPES], &FOLD_AND_COMMENT),
    ("python", "python", [PYTHON_KEYWORDS, ""], &FOLD_AND_COMMENT),
    ("cpp", "cpp", [CPP_KEYWORDS, "", "", "", "", ""], &FOLD_AND_COMMENT),
    // The classic C++ lexer serves the C-family script languages, one
    // keyword set each, exactly the arrangement the mature editors use.
    ("javascript", "cpp", [JAVASCRIPT_KEYWORDS, "", "", "", "", ""], &FOLD_AND_COMMENT),
    ("typescript", "cpp", [TYPESCRIPT_KEYWORDS, "", "", "", "", ""], &FOLD_AND_COMMENT),
    ("java", "cpp", [JAVA_KEYWORDS, "", "", "", "", ""], &FOLD_AND_COMMENT),
    ("csharp", "cpp", [CSHARP_KEYWORDS, "", "", "", "", ""], &FOLD_AND_COMMENT),
    ("go", "cpp", [GO_KEYWORDS, "", "", "", "", ""], &FOLD_AND_COMMENT),
    // The phpscript variant of the hypertext lexer takes the HTML
    // vocabulary in slot 0 and the PHP keywords in slot 4.
    ("php", "phpscript", [HTML_ELEMENTS_AND_ATTRIBUTES, "", "", "", PHP_KEYWORDS, ""],
     &FOLD_AND_HTML_COMMENT),
    ("html", "hypertext", [HTML_ELEMENTS_AND_ATTRIBUTES, "", "", "", "", ""],
     &FOLD_AND_HTML_COMMENT),
    ("xml", "xml", [HTML_ELEMENTS_AND_ATTRIBUTES, "", "", "", "", ""], &FOLD_ON),
    ("bash", "bash", [BASH_KEYWORDS], &FOLD_AND_COMMENT),
    ("batch", "batch", [BATCH_INTERNAL], &FOLD_ON),
    ("ruby", "ruby", [RUBY_KEYWORDS], &FOLD_AND_COMMENT),
    ("perl", "perl", [PERL_KEYWORDS], &FOLD_AND_COMMENT),
    ("lua", "lua", [LUA_KEYWORDS], &FOLD_ON),
    ("vb", "vb", [VB_KEYWORDS], &FOLD_ON),
    ("pascal", "pascal", [PASCAL_KEYWORDS], &FOLD_AND_COMMENT),
    ("erlang", "erlang", [ERLANG_KEYWORDS, ERLANG_BIFS], &FOLD_ON),
    ("d", "d", [D_KEYWORDS], &FOLD_AND_COMMENT),
    ("julia", "julia", [JULIA_KEYWORDS], &FOLD_AND_COMMENT),
    ("nim", "nim", [NIM_KEYWORDS], &FOLD_ON),
    ("gdscript", "gdscript", [GDSCRIPT_KEYWORDS], &FOLD_ON),
    ("smalltalk", "smalltalk", [SMALLTALK_SELECTORS], &FOLD_ON),
    ("makefile", "makefile", [MAKEFILE_DIRECTIVES], &FOLD_ON),
    ("ini", "props", [], &FOLD_ON),
    ("nsis", "nsis", [NSIS_FUNCTIONS], &FOLD_ON),
    // From here the lexers style by structure alone.
    ("diff", "diff", [], &FOLD_ON),
    ("verilog", "verilog", [], &FOLD_AND_COMMENT),
    // The first-party lexers ship their own default word lists.
    ("dockerfile", "dockerfile", [], &FOLD_ON),
    ("hcl", "hcl", [], &FOLD_ON),
    ("swift", "swift", [], &FOLD_ON),
    ("kotlin", "kotlin", [], &FOLD_ON),
    ("groovy", "groovy", [], &FOLD_ON),
    ("toml", "toml", [""], &FOLD_ON),
    ("yaml", "yaml", [""], &FOLD_ON),
}

impl LexLanguage {
    /// The configuration for a highlighter name, `None` when the
    /// first-party engine does not serve the name.
    pub fn for_highlighter(highlighter: &str) -> Option<LexLanguage> {
        SERVED_LANGUAGES
            .iter()
            .find(|served| served.name == highlighter)
            .map(|served| served.config)
    }

    /// Every language name the engine serves, in table order.
    pub fn served_languages() -> &'static [&'static str] {
        SERVED_LANGUAGE_NAMES
    }
}

/// One styled run: a byte range and the semantic style name the editor's
/// theme resolves (`None` for the editor's default style).
pub type StyleRun = (Range<usize>, Option<&'static str>);

/// The first-party engine's analysis of one document: the styled runs and
/// the foldable line ranges.
pub struct Analysis {
    /// The styled runs, in document order.
    pub styles: Vec<StyleRun>,
    /// The foldable line ranges, in document order. A range's start line
    /// is the fold header and its end line the last line the fold hides.
    pub folds: Vec<Range<usize>>,
}

/// Lexes a whole document through the first-party engine: creates the
/// configured lexer, supplies its word lists, and styles and folds the
/// document in place — the lexer writes its style bytes, line states,
/// and fold levels into the engine document through Syntax's Edit
/// adapter, without copying the text — then merges the style bytes into
/// runs mapped through the lexer's style-tag metadata. Returns `None`
/// when the lexer's name is not in the engine's catalogue.
pub fn analyse(text: &mut EngineDocument, language: &LexLanguage) -> Option<Analysis> {
    let module = catalogue().find_by_name(language.lexer)?;
    let classes = module.lex_classes;
    let mut lexer = create_lexer(language.lexer)?;
    for (slot, words) in language.word_lists.iter().enumerate() {
        lexer.word_list_set(slot as i32, words.as_bytes());
    }
    for (name, value) in language.props {
        lexer.property_set(name, value.as_bytes());
    }
    let length = text.len() as isize;
    {
        let mut host = EditDocument::new(text);
        lexer.lex(0, length, 0, &mut host);
        lexer.fold(0, length, 0, &mut host);
    }

    // The style bytes walk the document in order, so consecutive bytes
    // with one style form one run; each boundary closes the previous run.
    // Unstyled regions carry the engine's default style byte 0.
    let end = text.len();
    let mut styles: Vec<StyleRun> = Vec::new();
    let mut run_start = 0usize;
    let mut run_name: Option<Option<&'static str>> = None;
    for offset in 0..end {
        let name = style_name(classes, i32::from(text.style_at(offset)));
        if run_name != Some(name) {
            if offset > run_start
                && let Some(name) = run_name
            {
                styles.push((run_start..offset, name));
            }
            run_start = offset;
            run_name = Some(name);
        }
    }
    if end > run_start
        && let Some(name) = run_name
    {
        styles.push((run_start..end, name));
    }
    let folds = fold_ranges(text);
    Some(Analysis { styles, folds })
}

/// The fold conventions the engine's fold levels follow: the base level
/// every unindented line carries, the header flag a fold's first line
/// carries, and the mask that leaves a line's numeric level.
const FOLD_HEADER: i32 = 0x2000;
const FOLD_NUMBER: i32 = 0xfff;

/// Converts the engine document's fold levels into foldable line ranges:
/// a header line opens a range that runs through the deeper lines that
/// follow it.
fn fold_ranges(text: &EngineDocument) -> Vec<Range<usize>> {
    let lines = text.line_count();
    let levels: Vec<i32> = (0..lines).map(|line| text.get_fold_level(line)).collect();
    let mut ranges = Vec::new();
    for (line, level) in levels.iter().enumerate() {
        if level & FOLD_HEADER == 0 {
            continue;
        }
        let header = level & FOLD_NUMBER;
        let mut end = line;
        while levels
            .get(end + 1)
            .is_some_and(|next| next & FOLD_NUMBER > header)
        {
            end += 1;
        }
        if end > line {
            ranges.push(line..end);
        }
    }
    ranges
}

/// Maps a style number to the semantic style name its class tags carry,
/// `None` for the default style or a style the lexer's metadata does not
/// describe. The engine's tag vocabulary follows the classic
/// lexer-library conventions; the names are the editor's semantic style
/// names.
fn style_name(
    classes: &[notepadrust_syntax::character_category::LexicalClass],
    style: i32,
) -> Option<&'static str> {
    let class = classes.iter().find(|class| class.value == style)?;
    let tags = class.tags;
    if tags.contains("comment") {
        return Some(if tags.contains("documentation") {
            "comment.doc"
        } else {
            "comment"
        });
    }
    for (tag, name) in [
        ("keyword", "keyword"),
        ("string", "string"),
        ("numeric", "number"),
        ("number", "number"),
        ("operator", "operator"),
        ("preprocessor", "preproc"),
        ("macro", "preproc"),
        ("annotation", "attribute"),
        ("boolean", "boolean"),
        ("constant", "constant"),
        ("function", "function"),
        ("type", "type"),
        ("class", "type"),
        ("variable", "variable"),
        ("label", "label"),
        ("tag", "tag"),
        ("property", "property"),
        ("attribute", "attribute"),
    ] {
        if tags.contains(tag) {
            return Some(name);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn runs_for(text: &str, highlighter: &str) -> Vec<StyleRun> {
        let language = LexLanguage::for_highlighter(highlighter).expect("served language");
        let mut document = crate::text::from_str(text);
        analyse(&mut document, &language)
            .expect("the catalogue holds the lexer")
            .styles
    }

    /// The semantic name of the run that fully contains `needle`, or
    /// `None` when no run does (an out-of-bounds probe in tests).
    fn name_at<'a>(text: &'a str, runs: &[StyleRun], needle: &str) -> Option<Option<&'a str>> {
        let start = text.find(needle).expect("the needle is in the text");
        let end = start + needle.len();
        runs.iter()
            .find(|(range, _)| range.start <= start && end <= range.end)
            .map(|(_, name)| *name)
    }

    /// Every served language must produce at least one styled run with a
    /// semantic name on a representative sample; a language whose lexer
    /// cannot resolve any style would render plain and must not be
    /// served.
    #[test]
    fn every_served_language_styles_something_semantic() {
        let samples: &[(&str, &str)] = &[
            ("rust", "fn f() { let x = 1; } // c\n"),
            ("python", "def f():\n    pass\n"),
            ("cpp", "int main() { return 0; } // c\n"),
            ("javascript", "function f() { return null; } // c\n"),
            ("typescript", "function f(): void {} // c\n"),
            ("java", "class C { void f() {} } // c\n"),
            ("csharp", "namespace A { class C {} } // c\n"),
            ("go", "func f() { return } // c\n"),
            ("php", "<?php if (true) { echo 'x'; } ?>\n"),
            ("html", "<!-- c --><p class=\"x\">hi</p>\n"),
            ("xml", "<note><to>You</to></note>\n"),
            ("bash", "# c\nif true; then echo hi; fi\n"),
            ("batch", "rem c\necho hi\nif errorlevel 1 goto end\n"),
            ("ruby", "# c\ndef f\n  return nil\nend\n"),
            ("perl", "my $x = 1; # c\nprint $x;\n"),
            ("lua", "-- c\nlocal x = 1\nif x then end\n"),
            ("vb", "' c\nDim x As Integer\n"),
            ("pascal", "// c\nprogram P;\nbegin\nend.\n"),
            ("erlang", "%% c\nf(X) -> X.\n"),
            ("d", "// c\nint f() { return 1; }\n"),
            ("julia", "# c\nfunction f(x)\n  return x\nend\n"),
            ("nim", "# c\nproc f(): int = 1\n"),
            ("gdscript", "# c\nfunc f(x):\n  return x\n"),
            ("smalltalk", "\" c \"\n|x| x := 2.\n"),
            ("makefile", "# c\nifeq ($(X),1)\nall:\nendif\n"),
            ("ini", "; c\n[main]\nkey=value\n"),
            ("nsis", "; c\nSection \"m\"\nSectionEnd\n"),
            ("diff", "--- a/f\n+++ b/f\n-old\n+new\n"),
            ("verilog", "// c\nmodule m;\nendmodule\n"),
            ("dockerfile", "# c\nFROM rust\nRUN cargo build\n"),
            ("hcl", "# c\nresource \"b\" \"x\" {\n  n = \"v\"\n}\n"),
            ("swift", "// c\nfunc f() -> Int { return 1 }\n"),
            ("kotlin", "// c\nfun main() { val x = 1 }\n"),
            ("groovy", "// c\ndef f() { return 'x' }\n"),
            ("toml", "# c\n[table]\nkey = \"v\"\n"),
            ("yaml", "# c\nkey: value\n"),
        ];
        for (name, text) in samples {
            let runs = runs_for(text, name);
            assert!(
                runs.iter().any(|(_, style)| style.is_some()),
                "{name} must style at least one run semantically"
            );
        }
    }

    /// Every table row's lexer must exist in the engine's catalogue and
    /// accept its word lists and properties, and every row must be
    /// reachable through its own name.
    #[test]
    fn every_served_language_configures_a_catalogue_lexer() {
        for name in LexLanguage::served_languages() {
            let language = LexLanguage::for_highlighter(name)
                .unwrap_or_else(|| panic!("{name} must resolve to its own configuration"));
            assert!(
                catalogue().find_by_name(language.lexer).is_some(),
                "{} is not in the catalogue",
                language.lexer
            );
            let mut lexer = create_lexer(language.lexer)
                .unwrap_or_else(|| panic!("{} must be constructable", language.lexer));
            for (slot, words) in language.word_lists.iter().enumerate() {
                assert!(
                    lexer.word_list_set(slot as i32, words.as_bytes()) <= 0,
                    "{name}: word list slot {slot} rejected"
                );
            }
            for (key, value) in language.props {
                lexer.property_set(key, value.as_bytes());
            }
        }
    }

    #[test]
    fn served_language_names_are_unique() {
        let names = LexLanguage::served_languages();
        let mut sorted = names.to_vec();
        sorted.sort_unstable();
        sorted.dedup();
        assert_eq!(sorted.len(), names.len(), "language names must be unique");
    }

    #[test]
    fn rust_keywords_strings_and_comments_map_to_semantic_names() {
        let text = "// a comment\nlet text = \"a string\";\nfn main() {}\n";
        let runs = runs_for(text, "rust");
        assert_eq!(name_at(text, &runs, "//"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "let"), Some(Some("keyword")));
        assert_eq!(
            name_at(text, &runs, "text"),
            Some(None),
            "an identifier sits in an unstyled run"
        );
        assert_eq!(name_at(text, &runs, "\"a string\""), Some(Some("string")));
        assert_eq!(name_at(text, &runs, "fn"), Some(Some("keyword")));
    }

    #[test]
    fn python_keywords_map_to_semantic_names() {
        let text = "def main():\n    pass\n";
        let runs = runs_for(text, "python");
        assert_eq!(name_at(text, &runs, "def"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "main"), Some(None));
        assert_eq!(name_at(text, &runs, "pass"), Some(Some("keyword")));
    }

    #[test]
    fn unserved_languages_answer_none() {
        assert!(LexLanguage::for_highlighter("markdown-dialect").is_none());
        assert!(LexLanguage::for_highlighter("plaintext").is_none());
    }

    #[test]
    fn brace_folds_follow_the_engine_levels() {
        let text = "fn a() {\n    let x = {\n        1\n    };\n}\n";
        let language = LexLanguage::for_highlighter("rust").expect("rust");
        let mut document = crate::text::from_str(text);
        let analysis = analyse(&mut document, &language).expect("the catalogue holds the lexer");
        // The outer function fold hides lines 0..=4 and the inner block
        // lines 1..=3, both as inclusive line ranges.
        assert!(analysis.folds.contains(&(0..4)));
        assert!(analysis.folds.contains(&(1..3)));
    }

    #[test]
    fn runs_cover_the_whole_document_in_order() {
        let text = "let x = 1; // set\n";
        let runs = runs_for(text, "rust");
        let mut covered = 0usize;
        for (range, _) in &runs {
            assert_eq!(range.start, covered, "runs are ordered and gapless");
            covered = range.end;
        }
        assert_eq!(covered, text.len(), "runs cover the document exactly");
    }

    #[test]
    fn java_keywords_map_to_semantic_names() {
        let text = "public class Main { int x = 1; } // c\n";
        let runs = runs_for(text, "java");
        assert_eq!(name_at(text, &runs, "public"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "class"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "int"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "Main"), Some(None));
        assert_eq!(name_at(text, &runs, "// c"), Some(Some("comment")));
    }

    #[test]
    fn csharp_keywords_map_to_semantic_names() {
        let text = "namespace App { class C { int x = 1; } }\n";
        let runs = runs_for(text, "csharp");
        assert_eq!(name_at(text, &runs, "namespace"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "class"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "int"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "App"), Some(None));
    }

    #[test]
    fn go_keywords_and_predeclared_identifiers_map_to_semantic_names() {
        let text = "func main() { var x int = len(s) }\n";
        let runs = runs_for(text, "go");
        assert_eq!(name_at(text, &runs, "func"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "var"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "int"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "len"), Some(Some("keyword")));
    }

    #[test]
    fn html_elements_comments_and_values_map_to_semantic_names() {
        let text = "<!-- note --><p class=\"x\">hi</p>\n";
        let runs = runs_for(text, "html");
        assert_eq!(name_at(text, &runs, "<!-- note -->"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "p"), Some(Some("tag")));
        assert_eq!(name_at(text, &runs, "class"), Some(Some("attribute")));
        assert_eq!(name_at(text, &runs, "\"x\""), Some(Some("string")));
    }

    #[test]
    fn xml_elements_map_to_semantic_names() {
        let text = "<note><to>You</to></note>\n";
        let runs = runs_for(text, "xml");
        assert_eq!(name_at(text, &runs, "note"), Some(Some("tag")));
        assert_eq!(name_at(text, &runs, "to"), Some(Some("tag")));
    }

    #[test]
    fn php_keywords_map_to_semantic_names() {
        let text = "<?php if ($x) { echo \"y\"; } ?>\n";
        let runs = runs_for(text, "php");
        assert_eq!(name_at(text, &runs, "if"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "echo"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "\"y\""), Some(Some("string")));
    }

    #[test]
    fn ruby_keywords_map_to_semantic_names() {
        let text = "def main\n  return nil\nend\n";
        let runs = runs_for(text, "ruby");
        assert_eq!(name_at(text, &runs, "def"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "return"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "nil"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "end"), Some(Some("keyword")));
    }

    #[test]
    fn perl_keywords_and_comments_map_to_semantic_names() {
        let text = "my $x = 1; # c\nprint $x;\n";
        let runs = runs_for(text, "perl");
        assert_eq!(name_at(text, &runs, "my"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "print"), Some(Some("keyword")));
    }

    #[test]
    fn bash_keywords_map_to_semantic_names() {
        let text = "# c\nif [ -f x ]; then\n  echo hi\nfi\n";
        let runs = runs_for(text, "bash");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "if"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "then"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "fi"), Some(Some("keyword")));
    }

    #[test]
    fn batch_commands_and_comments_map_to_semantic_names() {
        let text = "rem setup\necho hello\nif errorlevel 1 goto end\n:end\n";
        let runs = runs_for(text, "batch");
        assert_eq!(name_at(text, &runs, "rem"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "echo"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "goto"), Some(Some("keyword")));
    }

    #[test]
    fn lua_keywords_and_comments_map_to_semantic_names() {
        let text = "-- c\nlocal x = 1\nif x then print(x) end\n";
        let runs = runs_for(text, "lua");
        assert_eq!(name_at(text, &runs, "-- c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "local"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "if"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "then"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "end"), Some(Some("keyword")));
    }

    #[test]
    fn vb_keywords_map_to_semantic_names() {
        let text = "' c\nDim x As Integer\nIf x Then End If\n";
        let runs = runs_for(text, "vb");
        assert_eq!(name_at(text, &runs, "' c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "Dim"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "As"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "If"), Some(Some("keyword")));
    }

    #[test]
    fn pascal_keywords_map_to_semantic_names() {
        let text = "program Demo;\nvar x: Integer;\nbegin\nend.\n";
        let runs = runs_for(text, "pascal");
        assert_eq!(name_at(text, &runs, "program"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "var"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "begin"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "end"), Some(Some("keyword")));
    }

    #[test]
    fn erlang_keywords_bifs_and_comments_map_to_semantic_names() {
        let text = "%% c\nf(L) -> hd(L).\n";
        let runs = runs_for(text, "erlang");
        assert_eq!(name_at(text, &runs, "%% c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "hd"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "L"), Some(None));
    }

    #[test]
    fn d_keywords_map_to_semantic_names() {
        let text = "// c\nint f() { return 1; }\n";
        let runs = runs_for(text, "d");
        assert_eq!(name_at(text, &runs, "// c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "int"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "return"), Some(Some("keyword")));
    }

    #[test]
    fn julia_keywords_map_to_semantic_names() {
        let text = "# c\nfunction f(x)\n  return x\nend\n";
        let runs = runs_for(text, "julia");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "function"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "return"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "end"), Some(Some("keyword")));
    }

    #[test]
    fn nim_keywords_map_to_semantic_names() {
        let text = "# c\nproc f(): int = 1\n";
        let runs = runs_for(text, "nim");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "proc"), Some(Some("keyword")));
        // `int` is a system type in Nim, not a keyword, so it stays
        // unstyled through the keyword-only list.
        assert_eq!(name_at(text, &runs, "int"), Some(None));
    }

    #[test]
    fn gdscript_keywords_map_to_semantic_names() {
        let text = "# c\nfunc f(x):\n  return x\n";
        let runs = runs_for(text, "gdscript");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "func"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "return"), Some(Some("keyword")));
    }

    #[test]
    fn smalltalk_selectors_and_comments_map_to_semantic_names() {
        let text = "\" c \"\nx ifTrue: [^1]\n";
        let runs = runs_for(text, "smalltalk");
        assert_eq!(name_at(text, &runs, "\" c \""), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "ifTrue"), Some(Some("keyword")));
    }

    #[test]
    fn makefile_directives_map_to_semantic_names() {
        let text = "# c\nifeq ($(X),1)\nall:\n\t@echo hi\nendif\n";
        let runs = runs_for(text, "makefile");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "ifeq"), Some(Some("preproc")));
        assert_eq!(name_at(text, &runs, "endif"), Some(Some("preproc")));
    }

    #[test]
    fn ini_sections_and_comments_map_to_semantic_names() {
        let text = "; c\n[main]\nkey=value\n";
        let runs = runs_for(text, "ini");
        assert_eq!(name_at(text, &runs, "; c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "main"), Some(Some("keyword")));
    }

    #[test]
    fn nsis_instructions_map_to_semantic_names() {
        let text = "; c\nSection \"main\"\n  SetOutPath $INSTDIR\nSectionEnd\n";
        let runs = runs_for(text, "nsis");
        assert_eq!(name_at(text, &runs, "; c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "SetOutPath"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "SectionEnd"), Some(Some("keyword")));
    }

    #[test]
    fn diff_headers_and_changes_map_to_semantic_names() {
        let text = "--- a/f\n+++ b/f\n@@ -1 +1 @@\n-old\n+new\n";
        let runs = runs_for(text, "diff");
        assert!(
            runs.iter().any(|(_, name)| name.is_some()),
            "diff styles the change markers"
        );
    }

    #[test]
    fn verilog_comments_style_semantically() {
        let text = "// c\nmodule m;\nendmodule\n";
        let runs = runs_for(text, "verilog");
        assert_eq!(name_at(text, &runs, "// c"), Some(Some("comment")));
    }

    #[test]
    fn dockerfile_first_party_defaults_style_instructions() {
        let text = "# c\nFROM rust:1\nRUN cargo build\n";
        let runs = runs_for(text, "dockerfile");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "FROM"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "RUN"), Some(Some("keyword")));
    }

    #[test]
    fn hcl_first_party_defaults_style_blocks() {
        let text = "# c\nresource \"aws_s3_bucket\" \"b\" {\n  name = \"x\"\n}\n";
        let runs = runs_for(text, "hcl");
        assert_eq!(name_at(text, &runs, "# c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "resource"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "\"x\""), Some(Some("string")));
    }

    #[test]
    fn swift_first_party_defaults_style_keywords() {
        let text = "// c\nfunc f() -> Int { return 1 }\n";
        let runs = runs_for(text, "swift");
        assert_eq!(name_at(text, &runs, "// c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "func"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "return"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "Int"), Some(Some("type")));
    }

    #[test]
    fn kotlin_first_party_defaults_style_keywords() {
        let text = "// c\nfun main() { val x = 1 }\n";
        let runs = runs_for(text, "kotlin");
        assert_eq!(name_at(text, &runs, "// c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "fun"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "val"), Some(Some("keyword")));
    }

    #[test]
    fn groovy_first_party_defaults_style_keywords() {
        let text = "// c\ndef f() { return 'x' }\n";
        let runs = runs_for(text, "groovy");
        assert_eq!(name_at(text, &runs, "// c"), Some(Some("comment")));
        assert_eq!(name_at(text, &runs, "def"), Some(Some("keyword")));
        assert_eq!(name_at(text, &runs, "return"), Some(Some("keyword")));
    }

    #[test]
    fn toml_and_yaml_stay_served() {
        assert!(LexLanguage::for_highlighter("toml").is_some());
        assert!(LexLanguage::for_highlighter("yaml").is_some());
    }
}

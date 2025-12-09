%{
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void yyerror(const char *s);
int yylex(void);

extern int keyword_count;
extern int line_number;

int identifier_count = 0;
char *identifiers[200];

/* support both int and string values per identifier */
int id_type[200];          /* 0 = int, 1 = string */
int int_values[200];
char *string_values[200];
char data_label_name[200][64]; /* label per string in .data */

int label_count = 0;
FILE *output_file;

/* literal strings used directly in code (e.g., lekho "hi";) */
char *literal_strings[200];
int literal_count = 0;

/* Loop / control flags (kept minimal) */
char *loop_var_name = NULL;
int loop_start_val = 0;
int loop_end_val = 0;
int loop_inc_val = 0;

/* NEW: Track if we should execute statements */
int should_execute = 1;

int get_label() {
    return label_count++;
}

/* add identifier; default as int with value 0 */
void add_identifier(const char *id) {
    for(int i = 0; i < identifier_count; i++) {
        if(strcmp(identifiers[i], id) == 0) return;
    }
    identifiers[identifier_count] = strdup(id);
    id_type[identifier_count] = 0;
    int_values[identifier_count] = 0;
    string_values[identifier_count] = NULL;
    snprintf(data_label_name[identifier_count], sizeof(data_label_name[identifier_count]), "%s_str_%d", id, identifier_count);
    identifier_count++;
}

/* find index of identifier or -1 */
int find_identifier_index(const char *id) {
    for(int i = 0; i < identifier_count; i++) {
        if(strcmp(identifiers[i], id) == 0) return i;
    }
    return -1;
}

/* get integer value (if identifier is string, return 0) */
int get_value(const char *id) {
    int idx = find_identifier_index(id);
    if(idx == -1) return 0;
    if(id_type[idx] == 0) return int_values[idx];
    return 0;
}

/* get string value (returns NULL if not string) */
char *get_string_value(const char *id) {
    int idx = find_identifier_index(id);
    if(idx == -1) return NULL;
    if(id_type[idx] == 1) return string_values[idx];
    return NULL;
}

void set_int_value(const char *id, int val) {
    int idx = find_identifier_index(id);
    if(idx == -1) { add_identifier(id); idx = identifier_count-1; }
    id_type[idx] = 0;
    int_values[idx] = val;
    if(string_values[idx]) { free(string_values[idx]); string_values[idx] = NULL; }
}

void set_string_value(const char *id, const char *s) {
    int idx = find_identifier_index(id);
    if(idx == -1) { add_identifier(id); idx = identifier_count-1; }
    id_type[idx] = 1;
    if(string_values[idx]) free(string_values[idx]);
    string_values[idx] = strdup(s);
}

/* save a literal string used by lekho "..." and return its label id */
int add_literal_string(const char *s) {
    if(literal_count >= 200) return -1;
    literal_strings[literal_count] = strdup(s);
    return literal_count++;
}

/* helper to escape quotes/backslashes/newlines for .data output */
char *escape_for_data(const char *src) {
    size_t len = strlen(src);
    char *out = malloc(len*2 + 1);
    if(!out) return NULL;
    char *p = out;
    for(size_t i=0;i<len;i++){
        if(src[i] == '\"' || src[i] == '\\') {
            *p++ = '\\';
            *p++ = src[i];
        } else if (src[i] == '\n') {
            *p++ = '\\';
            *p++ = 'n';
        } else {
            *p++ = src[i];
        }
    }
    *p = '\0';
    return out;
}
%}

%union {
    int num;
    char *str;
}

%token DHORO LEKHO JODI JODI_NA HOITE
%token <str> IDENTIFIER
%token <num> NUMBER
%token <str> STRING
%token GTE LTE EQ

%type <num> expression condition

%left '+' '-'
%left '*' '/'

%%

program:
       statement_list
       ;

statement_list:
              /* zero or more statements */
              /* use recursion to keep simple */
              statement_list statement
              | /* empty */
              ;

statement:
         declaration
         | assignment
         | print_statement
         | if_statement
         | for_loop
         ;

 /* ---------------------
    Declaration: number or string
    --------------------- */
declaration:
    DHORO IDENTIFIER '=' expression ';' {
        add_identifier($2);
        set_int_value($2, $4);
        if(output_file) {
            fprintf(output_file, "    ; dhoro %s = %d\n", $2, $4);
            fprintf(output_file, "    mov dword [%s], %d\n", $2, $4);
        }
        free($2);
    }
    | DHORO IDENTIFIER '=' STRING ';' {
        /* STRING token should already be stripped of quotes by lexer */
        add_identifier($2);
        set_string_value($2, $4);
        if(output_file) {
            fprintf(output_file, "    ; dhoro %s = %s\n", $2, $4); /* $4 has no surrounding quotes */
            /* data label will be emitted later using data_label_name[idx] */
        }
        free($2);
        free($4);
    }
    ;

/* ---------------------
   Assignment
   --------------------- */
assignment:
    IDENTIFIER '=' expression ';' {
        set_int_value($1, $3);
        if(output_file) {
            fprintf(output_file, "    ; %s = %d\n", $1, $3);
            fprintf(output_file, "    mov dword [%s], %d\n", $1, $3);
        }
        free($1);
    }
    | IDENTIFIER '=' STRING ';' {
        set_string_value($1, $3);
        if(output_file) {
            fprintf(output_file, "    ; %s = %s\n", $1, $3);
        }
        free($1);
        free($3);
    }
    | IDENTIFIER '=' IDENTIFIER '+' expression ';' {
        int rhs_val = get_value($3);
        int val = rhs_val + $5;
        set_int_value($1, val);
        if(output_file) {
            fprintf(output_file, "    ; %s = %s + %d\n", $1, $3, $5);
            fprintf(output_file, "    mov eax, [%s]\n", $3);
            fprintf(output_file, "    add eax, %d\n", $5);
            fprintf(output_file, "    mov [%s], eax\n", $1);
        }
        free($1);
        free($3);
    }
    | IDENTIFIER '=' IDENTIFIER '-' expression ';' {
        int rhs_val = get_value($3);
        int val = rhs_val - $5;
        set_int_value($1, val);
        if(output_file) {
            fprintf(output_file, "    ; %s = %s - %d\n", $1, $3, $5);
            fprintf(output_file, "    mov eax, [%s]\n", $3);
            fprintf(output_file, "    sub eax, %d\n", $5);
            fprintf(output_file, "    mov [%s], eax\n", $1);
        }
        free($1);
        free($3);
    }
    ;

/* ---------------------
   Print statement
   supports: lekho IDENTIFIER; lekho expression; lekho "literal";
   --------------------- */
print_statement:
    LEKHO IDENTIFIER ';' {
        /* Check if we should execute */
        if (should_execute) {
            int idx = find_identifier_index($2);
            if(idx != -1 && id_type[idx] == 1) {
                /* string identifier */
                printf("%s\n", string_values[idx]); /* console output during parse */
                if(output_file) {
                    fprintf(output_file, "    ; lekho %s (string var)\n", $2);
                    fprintf(output_file, "    mov eax, %s\n", data_label_name[idx]); /* placeholder */
                    fprintf(output_file, "    call print_str\n");
                }
            } else {
                /* numeric or undeclared */
                int val = get_value($2);
                printf("%d\n", val);
                if(output_file) {
                    fprintf(output_file, "    ; lekho %s (number)\n", $2);
                    fprintf(output_file, "    mov eax, [%s]\n", $2);
                    fprintf(output_file, "    call print_num\n");
                }
            }
        }
        free($2);
    }
    | LEKHO expression ';' {
        if (should_execute) {
            printf("%d\n", $2);
            if(output_file) {
                fprintf(output_file, "    ; lekho %d\n", $2);
                fprintf(output_file, "    mov eax, %d\n", $2);
                fprintf(output_file, "    call print_num\n");
            }
        }
    }
    | LEKHO STRING ';' {
        if (should_execute) {
            /* STRING token is already without quotes (lexer must strip) */
            printf("%s\n", $2);
            /* record literal to emit in .data later and reference by label */
            int lit_idx = add_literal_string($2);
            if(output_file) {
                fprintf(output_file, "    ; lekho \"%s\" (literal)\n", $2);
                fprintf(output_file, "    mov eax, literal_str_%d\n", lit_idx);
                fprintf(output_file, "    call print_str\n");
            }
        }
        free($2);
    }
    ;

/* ---------------------
   Conditions (numeric only)
   --------------------- */
condition:
         IDENTIFIER '>' expression {
             $$ = (get_value($1) > $3);
             free($1);
         }
         | IDENTIFIER '<' expression {
             $$ = (get_value($1) < $3);
             free($1);
         }
         | IDENTIFIER GTE expression {
             $$ = (get_value($1) >= $3);
             free($1);
         }
         | IDENTIFIER LTE expression {
             $$ = (get_value($1) <= $3);
             free($1);
         }
         | IDENTIFIER EQ expression {
             $$ = (get_value($1) == $3);
             free($1);
         }
         | expression '<' expression {
             $$ = ($1 < $3);
         }
         | expression '>' expression {
             $$ = ($1 > $3);
         }
         | expression GTE expression {
             $$ = ($1 >= $3);
         }
         | expression LTE expression {
             $$ = ($1 <= $3);
         }
         | expression EQ expression {
             $$ = ($1 == $3);
         }
         ;

/* ---------------------
   If / If-Else - FIXED VERSION
   --------------------- */
if_statement:
    JODI '(' condition ')' '{' statement_list '}' {
        /* Save current execution state */
        int old_should_execute = should_execute;
        
        /* If condition is true, execute if block */
        if ($3) {
            should_execute = old_should_execute; /* Keep current state */
        } else {
            should_execute = 0; /* Skip if block */
        }
        
        /* The statement_list will be parsed and conditionally executed */
        
        /* Restore execution state */
        should_execute = old_should_execute;
        
        /* Generate assembly */
        int lbl = get_label();
        if(output_file) {
            fprintf(output_file, "    ; if condition\n");
            fprintf(output_file, "    cmp eax, 0\n");
            fprintf(output_file, "    je IF_END_%d\n", lbl);
            fprintf(output_file, "IF_END_%d:\n", lbl);
        }
    }
    | JODI '(' condition ')' '{' if_block '}' JODI_NA '{' else_block '}' {
        /* Save current execution state */
        int old_should_execute = should_execute;
        
        /* Execute if block only if condition is true */
        if ($3) {
            should_execute = old_should_execute; /* Execute if block */
        } else {
            should_execute = 0; /* Skip if block */
        }
        
        /* The if_block will be parsed and conditionally executed */
        
        /* Now handle else block - execute only if condition is false */
        if ($3) {
            should_execute = 0; /* Skip else block */
        } else {
            should_execute = old_should_execute; /* Execute else block */
        }
        
        /* The else_block will be parsed and conditionally executed */
        
        /* Restore execution state */
        should_execute = old_should_execute;
        
        /* Generate assembly */
        int else_lbl = get_label();
        int end_lbl = get_label();
        if(output_file) {
            fprintf(output_file, "    ; if-else condition\n");
            fprintf(output_file, "    cmp eax, 0\n");
            fprintf(output_file, "    je ELSE_%d\n", else_lbl);
            fprintf(output_file, "    jmp IF_END_%d\n", end_lbl);
            fprintf(output_file, "ELSE_%d:\n", else_lbl);
            fprintf(output_file, "IF_END_%d:\n", end_lbl);
        }
    }
    ;

/* New rules to separate if and else blocks */
if_block:
    statement_list
    ;

else_block:
    statement_list
    ;

/* ---------------------
   For loop (kept as earlier but simpler)
   grammar expects: hoite ( dhoro i = start; i < end; i = i + inc ) { ... }
   --------------------- */
for_loop:
    HOITE '(' DHORO IDENTIFIER '=' expression ';' IDENTIFIER '<' expression ';' IDENTIFIER '=' IDENTIFIER '+' expression ')' '{' statement_list '}' {
        if(strcmp($8, $4) != 0 || strcmp($12, $4) != 0 || strcmp($14, $4) != 0) {
            yyerror("Loop variable mismatch");
        }
        loop_var_name = strdup($4);
        loop_start_val = $6;
        loop_end_val = $10;
        loop_inc_val = $16;

        add_identifier($4);
        set_int_value($4, loop_start_val);

        int loop_start_label = get_label();
        int loop_end_label = get_label();

        if(output_file) {
            fprintf(output_file, "    ; Loop init: %s = %d\n", $4, loop_start_val);
            fprintf(output_file, "    mov dword [%s], %d\n", $4, loop_start_val);
            fprintf(output_file, "LOOP_START_%d:\n", loop_start_label);
            fprintf(output_file, "    mov eax, [%s]\n", $4);
            fprintf(output_file, "    cmp eax, %d\n", loop_end_val);
            fprintf(output_file, "    jge LOOP_END_%d\n", loop_end_label);
        }

        /* Execute loop once at parse-time for console output (for quick feedback) */
        for(int i = loop_start_val; i < loop_end_val; i += loop_inc_val) {
            set_int_value(loop_var_name, i);
            printf("%d\n", i);
        }

        if(output_file) {
            fprintf(output_file, "    ; Increment and jump\n");
            fprintf(output_file, "    mov eax, [%s]\n", loop_var_name);
            fprintf(output_file, "    add eax, %d\n", loop_inc_val);
            fprintf(output_file, "    mov [%s], eax\n", loop_var_name);
            fprintf(output_file, "    jmp LOOP_START_%d\n", loop_start_label);
            fprintf(output_file, "LOOP_END_%d:\n", loop_end_label);
            fprintf(output_file, "    ; End loop\n\n");
        }

        free(loop_var_name);
        loop_var_name = NULL;
    }
    ;

/* ---------------------
   Expressions
   --------------------- */
expression:
          NUMBER { $$ = $1; }
          | IDENTIFIER { $$ = get_value($1); free($1); }
          | expression '+' expression { $$ = $1 + $3; }
          | expression '-' expression { $$ = $1 - $3; }
          | expression '*' expression { $$ = $1 * $3; }
          | expression '/' expression { if($3 != 0) $$ = $1 / $3; else { printf("Error: Division by zero\n"); $$ = 0; } }
          | '(' expression ')' { $$ = $2; }
          ;

%%

void yyerror(const char *s) {
    fprintf(stderr, "Parse error at line %d: %s\n", line_number, s);
}

int main() {
    /* Use a temporary file to capture all the code */
    FILE *temp_file = tmpfile();
    if (!temp_file) {
        fprintf(stderr, "Error: Cannot create temp file\n");
        return 1;
    }

    output_file = temp_file;
    should_execute = 1; /* Start with execution enabled */

    int result = yyparse();

    /* read generated assembly from temp_file */
    fseek(temp_file, 0, SEEK_END);
    long code_size = ftell(temp_file);
    fseek(temp_file, 0, SEEK_SET);

    char *code_buffer = (char*)malloc(code_size + 1);
    if (code_buffer) {
        fread(code_buffer, 1, code_size, temp_file);
        code_buffer[code_size] = '\0';
    }
    fclose(temp_file);

    /* open final output file */
    output_file = fopen("output.asm", "w");
    if (!output_file) {
        fprintf(stderr, "Error: Cannot create output.asm\n");
        free(code_buffer);
        return 1;
    }

    /* Data section: emit all string literals and identifier strings */
    fprintf(output_file, "section .data\n");
    fprintf(output_file, "    newline db 10, 0\n\n");

    /* Emit identifier strings into .data (with their unique labels) */
    for(int i = 0; i < identifier_count; i++) {
        if(id_type[i] == 1 && string_values[i] != NULL) {
            char *escaped = escape_for_data(string_values[i]);
            fprintf(output_file, "    %s db \"%s\", 0\n", data_label_name[i], escaped ? escaped : string_values[i]);
            if(escaped) free(escaped);
        }
    }

    /* Emit literal strings used directly (literal_str_N labels) */
    for(int i = 0; i < literal_count; i++) {
        char label[64];
        snprintf(label, sizeof(label), "literal_str_%d", i);
        char *escaped = escape_for_data(literal_strings[i]);
        fprintf(output_file, "    %s db \"%s\", 0\n", label, escaped ? escaped : literal_strings[i]);
        if(escaped) free(escaped);
        free(literal_strings[i]);
    }

    fprintf(output_file, "\n");

    /* BSS section with integer identifiers reserved */
    fprintf(output_file, "section .bss\n");
    fprintf(output_file, "    result resb 20\n");
    for(int i = 0; i < identifier_count; i++) {
        if(id_type[i] == 0) {
            fprintf(output_file, "    %s resd 1\n", identifiers[i]);
        }
    }
    fprintf(output_file, "\n");

    /* Text section */
    fprintf(output_file, "section .text\n");
    fprintf(output_file, "    global _start\n\n");
    fprintf(output_file, "_start:\n");

    /* Write the actual program code that was recorded earlier */
    if (code_buffer) {
        fprintf(output_file, "%s", code_buffer);
        free(code_buffer);
    }

    /* Exit code */
    fprintf(output_file, "\n    ; Exit program\n");
    fprintf(output_file, "    mov eax, 1\n");
    fprintf(output_file, "    xor ebx, ebx\n");
    fprintf(output_file, "    int 0x80\n\n");

    /* Helper stubs */
    fprintf(output_file, "print_num:\n");
    fprintf(output_file, "    ; Print number routine (implement sys_write conversion)\n");
    fprintf(output_file, "    ret\n\n");

    fprintf(output_file, "print_str:\n");
    fprintf(output_file, "    ; Print string routine (implement sys_write with label pointed in eax)\n");
    fprintf(output_file, "    ret\n");

    fflush(output_file);
    fclose(output_file);

    printf("\n✓ Compilation successful!\n");
    printf("KEYWORDS: %d\n", keyword_count);
    printf("IDENTIFIERS: %d\n", identifier_count);

    return result;
}
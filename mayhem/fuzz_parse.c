/*
 * libFuzzer harness for the cAT AT-command parser.
 *
 * Drives the full parser FSM (cat_init + cat_service loop) exactly the way the
 * upstream tests do: the fuzz input becomes the byte stream returned by the io
 * read() callback, and cat_service() is pumped until the stream is drained. A
 * representative command table (run/read/write/test handlers + every variable
 * type: signed int, unsigned int, hex number, hex buffer, string) is registered
 * so the fuzzer can reach the argument-parsing, formatting and hold-state paths
 * in src/cat.c.
 */
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <stdbool.h>

#include "cat.h"

static const uint8_t *g_data;
static size_t g_size;
static size_t g_pos;

static int read_char(char *ch)
{
        if (g_pos >= g_size)
                return 0;
        *ch = (char)g_data[g_pos++];
        return 1;
}

static int write_char(char ch)
{
        /* sink output; return 1 = byte accepted */
        (void)ch;
        return 1;
}

static struct cat_io_interface iface = {
        .read = read_char,
        .write = write_char,
};

/* backing storage for the registered variables */
static int32_t v_int;
static uint32_t v_uint;
static uint32_t v_hex;
static uint8_t v_buf_hex[16];
static char v_buf_str[16];

static int hold_counter;

static cat_return_state cmd_run(const struct cat_command *cmd)
{
        (void)cmd;
        return CAT_RETURN_STATE_OK;
}

static cat_return_state cmd_run_hold(const struct cat_command *cmd)
{
        (void)cmd;
        if (hold_counter++ < 2)
                return CAT_RETURN_STATE_HOLD;
        return CAT_RETURN_STATE_HOLD_EXIT_OK;
}

static cat_return_state cmd_write(const struct cat_command *cmd, const uint8_t *data,
                                  const size_t data_size, const size_t args_num)
{
        (void)cmd;
        (void)data;
        (void)data_size;
        (void)args_num;
        return CAT_RETURN_STATE_OK;
}

static cat_return_state cmd_read(const struct cat_command *cmd, uint8_t *data,
                                 size_t *data_size, const size_t max_data_size)
{
        (void)cmd;
        (void)data;
        (void)data_size;
        (void)max_data_size;
        return CAT_RETURN_STATE_DATA_OK;
}

static cat_return_state cmd_test(const struct cat_command *cmd, uint8_t *data,
                                 size_t *data_size, const size_t max_data_size)
{
        (void)cmd;
        (void)data;
        (void)data_size;
        (void)max_data_size;
        return CAT_RETURN_STATE_OK;
}

static struct cat_variable vars[] = {
        { .name = "i",  .type = CAT_VAR_INT_DEC,    .data = &v_int,     .data_size = sizeof(v_int),     .access = CAT_VAR_ACCESS_READ_WRITE },
        { .name = "u",  .type = CAT_VAR_UINT_DEC,   .data = &v_uint,    .data_size = sizeof(v_uint),    .access = CAT_VAR_ACCESS_READ_WRITE },
        { .name = "x",  .type = CAT_VAR_NUM_HEX,    .data = &v_hex,     .data_size = sizeof(v_hex),     .access = CAT_VAR_ACCESS_READ_WRITE },
        { .name = "b",  .type = CAT_VAR_BUF_HEX,    .data = v_buf_hex,  .data_size = sizeof(v_buf_hex), .access = CAT_VAR_ACCESS_READ_WRITE },
        { .name = "s",  .type = CAT_VAR_BUF_STRING, .data = v_buf_str,  .data_size = sizeof(v_buf_str), .access = CAT_VAR_ACCESS_READ_WRITE },
};

static struct cat_command cmds[] = {
        {
                .name = "A",
                .run = cmd_run,
        },
        {
                .name = "+SET",
                .write = cmd_write,
                .read = cmd_read,
                .var = vars,
                .var_num = sizeof(vars) / sizeof(vars[0]),
        },
        {
                .name = "+AUTO",
                .var = vars,
                .var_num = sizeof(vars) / sizeof(vars[0]),
        },
        {
                .name = "+T",
                .test = cmd_test,
                .only_test = true,
        },
        {
                .name = "+HOLD",
                .run = cmd_run_hold,
        },
};

static struct cat_command_group cmd_group = {
        .name = "standard",
        .cmd = cmds,
        .cmd_num = sizeof(cmds) / sizeof(cmds[0]),
};

static struct cat_command_group *cmd_desc[] = { &cmd_group };

static uint8_t work_buf[256];

static struct cat_descriptor desc = {
        .cmd_group = cmd_desc,
        .cmd_group_num = sizeof(cmd_desc) / sizeof(cmd_desc[0]),
        .buf = work_buf,
        .buf_size = sizeof(work_buf),
};

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
        struct cat_object at;

        g_data = data;
        g_size = size;
        g_pos = 0;
        hold_counter = 0;

        cat_init(&at, &desc, &iface, NULL);

        /* pump the fsm until the input stream is drained; the iteration cap
         * bounds pathological hold/busy states so no input can spin forever */
        size_t budget = size * 16 + 4096;
        while (cat_service(&at) != 0 && budget-- > 0) {
        }

        return 0;
}

-- Audio provider: record a voice note from the microphone or attach an audio
-- file. Agents can't listen, so the audio is transcribed locally and the text
-- is what goes into the prompt (plus the file path).
--
-- Transcription (first one found):
--   · whisper.cpp  `whisper-cli`  model: $WHISPER_MODEL or ~/.local/share/whisper/ggml-*.bin
--   · OpenAI       `whisper`      (python-openai-whisper), model "base"
-- Without either the audio is still attached, with a note that it has no transcript.
-- Recording uses pw-record (PipeWire) or arecord; ffmpeg converts to 16 kHz mono.
local nf = require("lenn.icons")

local M = {
  name = "Audio",
  icon = nf.audio or "󰍬",
  extensions = { "wav", "mp3", "ogg", "oga", "opus", "m4a", "flac", "webm", "aac" },
}

local function audio_dir()
  local dir = vim.fn.stdpath("cache") .. "/agent-context/audio"
  vim.fn.mkdir(dir, "p")
  return dir
end

local function is_audio(path)
  return vim.tbl_contains(M.extensions, (path:match("%.([%w]+)$") or ""):lower())
end

function M.available()
  return true
end

--- Seconds of audio (ffprobe), or nil.
local function duration(path)
  if vim.fn.executable("ffprobe") == 0 then return nil end
  local res = vim.system({ "ffprobe", "-v", "error", "-show_entries", "format=duration",
    "-of", "default=nw=1:nk=1", path }, { text = true }):wait(5000)
  return tonumber(vim.trim(res.stdout or ""))
end

function M.format_duration(secs)
  if not secs then return "" end
  secs = math.floor(secs + 0.5)
  return ("%d:%02d"):format(math.floor(secs / 60), secs % 60)
end

local function whisper_model()
  if vim.env.WHISPER_MODEL and vim.fn.filereadable(vim.env.WHISPER_MODEL) == 1 then return vim.env.WHISPER_MODEL end
  local found = vim.fn.globpath(vim.fn.expand("~/.local/share/whisper"), "ggml-*.bin", false, true)
  return found[1]
end

--- Which transcriber is installed: "whisper.cpp" | "openai-whisper" | nil, detail
function M.transcriber()
  if vim.fn.executable("whisper-cli") == 1 then
    local model = whisper_model()
    if model then return "whisper.cpp", model end
    return nil, "whisper-cli sin modelo (descarga uno en ~/.local/share/whisper/ggml-base.bin)"
  end
  if vim.fn.executable("whisper") == 1 then return "openai-whisper" end
  return nil, "no hay whisper instalado"
end

--- Transcribes asynchronously; cb(text|nil, err). Cached next to the audio as .txt.
function M.transcribe(path, cb)
  local cache = path .. ".txt"
  if vim.fn.filereadable(cache) == 1 then return cb(table.concat(vim.fn.readfile(cache), "\n")) end
  local kind, detail = M.transcriber()
  if not kind then return cb(nil, detail) end

  local wav = audio_dir() .. "/" .. vim.fn.fnamemodify(path, ":t:r") .. "-16k.wav"
  local function run_whisper()
    local cmd
    if kind == "whisper.cpp" then
      cmd = { "whisper-cli", "-m", detail, "-f", wav, "-l", "auto", "-nt", "-np" }
    else
      cmd = { "whisper", wav, "--model", "base", "--output_format", "txt", "--output_dir", audio_dir(), "--fp16", "False" }
    end
    vim.system(cmd, { text = true }, function(res)
      vim.schedule(function()
        local text
        if kind == "whisper.cpp" then
          text = vim.trim(res.stdout or "")
        else
          local out = audio_dir() .. "/" .. vim.fn.fnamemodify(wav, ":t:r") .. ".txt"
          text = vim.fn.filereadable(out) == 1 and vim.trim(table.concat(vim.fn.readfile(out), "\n")) or ""
        end
        if res.code ~= 0 or text == "" then return cb(nil, "la transcripción falló") end
        vim.fn.writefile(vim.split(text, "\n", { plain = true }), cache)
        cb(text)
      end)
    end)
  end
  if vim.fn.executable("ffmpeg") == 1 then
    vim.system({ "ffmpeg", "-y", "-loglevel", "error", "-i", path, "-ar", "16000", "-ac", "1", wav }, {},
      function(res)
        if res.code ~= 0 then return vim.schedule(function() cb(nil, "ffmpeg no pudo convertir el audio") end) end
        run_whisper()
      end)
  else
    wav = path
    run_whisper()
  end
end

--- An item starts transcribing as soon as it is created, so the text is
--- usually ready by the time the message is sent.
function M.make_item(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ":p"))
  local secs = duration(path)
  local item = {
    provider = "audio",
    key = "audio:" .. path,
    label = "@Audio:" .. vim.fn.fnamemodify(path, ":t") .. (secs and (" (" .. M.format_duration(secs) .. ")") or ""),
    path = path,
    seconds = secs,
    transcribing = true,
  }
  M.transcribe(path, function(text, err)
    item.transcribing = false
    item.transcript, item.transcript_error = text, err
  end)
  return item
end

-- ─── Recording ──────────────────────────────────────────────────────────────

--- Records from the default microphone until <CR> (keep) or <Esc>/q (discard).
function M.record(cb)
  local path = ("%s/nota-%s.wav"):format(audio_dir(), os.date("%Y%m%d-%H%M%S"))
  local cmd
  if vim.fn.executable("pw-record") == 1 then
    cmd = { "pw-record", "--rate", "16000", "--channels", "1", path }
  elseif vim.fn.executable("arecord") == 1 then
    cmd = { "arecord", "-q", "-f", "S16_LE", "-r", "16000", "-c", "1", path }
  else
    vim.notify("No hay pw-record ni arecord para grabar", vim.log.levels.ERROR)
    return cb(nil)
  end
  local ok, job = pcall(vim.system, cmd)
  if not ok then
    vim.notify("No se pudo grabar: " .. tostring(job), vim.log.levels.ERROR)
    return cb(nil)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local width = 44
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor", style = "minimal", border = "rounded", width = width, height = 3,
    row = math.floor((vim.o.lines - 3) / 2), col = math.floor((vim.o.columns - width) / 2),
    title = " 󰍬 Nota de voz ", title_pos = "center",
  })
  local started, timer, finished = vim.uv.now(), vim.uv.new_timer(), false
  local function draw()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    local secs = (vim.uv.now() - started) / 1000
    local dot = math.floor(secs * 2) % 2 == 0 and "●" or " "
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "", ("   %s  Grabando…  %s"):format(dot, M.format_duration(secs)),
      "   <CR> terminar · <Esc>/q descartar",
    })
    local ns = vim.api.nvim_create_namespace("lenn_audio_rec")
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.api.nvim_buf_set_extmark(buf, ns, 1, 3, { end_col = 3 + #dot, hl_group = "DiagnosticError" })
    vim.api.nvim_buf_set_extmark(buf, ns, 2, 0, { end_row = 3, hl_group = "Comment" })
  end
  draw()
  timer:start(250, 250, vim.schedule_wrap(draw))

  local function stop(keep)
    if finished then return end
    finished = true
    timer:stop(); timer:close()
    pcall(vim.api.nvim_win_close, win, true)
    job:kill(2) -- SIGINT: the recorder finalizes the WAV header
    vim.system({ "sleep", "0.3" }, {}, function()
      vim.schedule(function()
        if not keep or vim.fn.getfsize(path) <= 44 then
          vim.fn.delete(path)
          return cb(nil)
        end
        cb(M.make_item(path))
      end)
    end)
  end
  for _, lhs in ipairs({ "<CR>", "<Space>" }) do
    vim.keymap.set("n", lhs, function() stop(true) end, { buffer = buf, nowait = true })
  end
  for _, lhs in ipairs({ "<Esc>", "q" }) do
    vim.keymap.set("n", lhs, function() stop(false) end, { buffer = buf, nowait = true })
  end
  vim.api.nvim_create_autocmd("BufLeave", { buffer = buf, once = true, callback = function() stop(true) end })
end

-- ─── Picking ────────────────────────────────────────────────────────────────

local function from_path(cb)
  vim.ui.input({ prompt = "Archivo de audio: ", default = vim.fn.expand("~/"), completion = "file" }, function(input)
    if not input or vim.trim(input) == "" then return cb(nil) end
    local path = vim.fn.expand(vim.trim(input))
    if vim.fn.filereadable(path) ~= 1 or not is_audio(path) then
      vim.notify("No es un archivo de audio legible: " .. path, vim.log.levels.WARN)
      return cb(nil)
    end
    cb(M.make_item(path))
  end)
end

local function from_project(ctx, cb)
  local chosen
  Snacks.picker.files({
    title = "Adjuntar audio del proyecto",
    cwd = ctx.cwd,
    ft = M.extensions,
    confirm = function(picker, item) chosen = item; picker:close() end,
    on_close = function()
      vim.schedule(function()
        if not chosen or not chosen.file then return cb(nil) end
        local file = chosen.file:match("^/") and chosen.file or ((chosen.cwd or ctx.cwd) .. "/" .. chosen.file)
        cb(M.make_item(file))
      end)
    end,
  })
end

function M.items(ctx, cb)
  local kind, detail = M.transcriber()
  local note = kind and ("transcribe con " .. kind) or ("sin transcripción: " .. detail)
  vim.ui.select({ "record", "project", "path" }, {
    prompt = "Adjuntar audio  (" .. note .. ")",
    format_item = function(id)
      return ({ record = "󰍬  Grabar nota de voz", project = "  Audio del proyecto", path = "  Desde ruta…" })[id]
    end,
  }, function(choice)
    if choice == "record" then M.record(cb)
    elseif choice == "project" and rawget(_G, "Snacks") then from_project(ctx, cb)
    elseif choice then from_path(cb)
    else cb(nil) end
  end)
end

function M.resolve(item)
  if vim.fn.filereadable(item.path) ~= 1 then return nil, "audio no encontrado: " .. item.path end
  -- Give a running transcription a little time to finish
  if item.transcribing then vim.wait(120000, function() return not item.transcribing end, 200) end
  local attrs = { path = item.path, duration = M.format_duration(item.seconds) }
  if item.transcript then
    return { tag = "audio", attrs = attrs,
      body = "Nota de voz del usuario. Transcripción:\n" .. item.transcript }
  end
  attrs.transcript = "none"
  return { tag = "audio", attrs = attrs,
    body = "El usuario adjuntó un audio pero no hay transcripción (" .. (item.transcript_error or "?")
      .. "). Si lo necesitas, dile que instale whisper para poder escucharlo." }
end

return M

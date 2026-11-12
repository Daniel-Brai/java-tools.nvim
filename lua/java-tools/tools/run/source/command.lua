---@mod java-tools.tools.run.source.command commands that run a source file
---
---@brief [[
---The argument lists for a source file: `java File.java` through the source launcher, or
---javac into a cache folder and `java -cp` on the result. Compiled classes never go next
---to the sources.
---@brief ]]

local configs = require('java-tools.tools.run.configs')

local M = {}

---@class java-tools.run.source.Plan
---@field features java-tools.run.source.Features
---@field keys string[] The features the file uses.
---@field jdk java-tools.Jdk
---@field preview boolean Needs `--enable-preview`.
---@field launch boolean Runs through the source launcher, else javac first.

---@class java-tools.run.source.Command
---@field compile? string[] javac, run first.
---@field out? string Folder of the compiled classes.
---@field run string[]

---Where the classes of a file compile to.
---@param file string
---@return string
function M.out_dir(file)
  return vim.fs.joinpath(vim.fn.stdpath('cache') --[[@as string]], 'java-tools', 'run', vim.fn.sha256(file):sub(1, 12))
end

---The commands of a plan.
---@param plan java-tools.run.source.Plan
---@param cfg java-tools.run.Config
---@return java-tools.run.source.Command
function M.build(plan, cfg)
  local f, major = plan.features, plan.jdk.major
  local run = { plan.jdk.java }
  local flags = plan.preview and { '--enable-preview' } or {}

  if plan.launch then
    vim.list_extend(run, flags)
    vim.list_extend(run, plan.preview and { '--source', tostring(major) } or {})
    vim.list_extend(run, configs.words(cfg.vm_options))
    table.insert(run, f.file)
    vim.list_extend(run, configs.words(cfg.args))

    return { run = run }
  end

  local out = M.out_dir(f.file)
  local compile = { vim.fs.joinpath(plan.jdk.path, 'bin', 'javac') }

  vim.list_extend(compile, flags)
  vim.list_extend(compile, plan.preview and { '--release', tostring(major) } or {})
  vim.list_extend(compile, { '-d', out, f.file })
  vim.list_extend(compile, f.siblings)

  vim.list_extend(run, flags)
  vim.list_extend(run, configs.words(cfg.vm_options))
  vim.list_extend(run, { '-cp', out, f.class })
  vim.list_extend(run, configs.words(cfg.args))

  return { compile = compile, out = out, run = run }
end

return M

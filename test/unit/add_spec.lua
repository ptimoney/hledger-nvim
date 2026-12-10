local add = require("hledger.add")
local config = require("hledger.config")

describe("add", function()
  before_each(function()
    config.setup({})
  end)

  describe("parse_date", function()
    it("fills missing parts from the default", function()
      assert.equal("2026-12-07", add.parse_date("07", "2026-12-01"))
      assert.equal("2026-03-04", add.parse_date("03-04", "2026-12-01"))
      assert.equal("2025-03-04", add.parse_date("2025-03-04", "2026-12-01"))
    end)
    it("rejects impossible dates", function()
      assert.is_nil(add.parse_date("02-30", "2026-01-01"))
      assert.is_nil(add.parse_date("x", "2026-01-01"))
    end)
  end)

  describe("posting", function()
    it("ends the amount at the width column", function()
      local l = add.posting("expenses:food", 84, "MXN", 51)
      assert.equal("    expenses:food" .. (" "):rep(51 - 13 - 5) .. "84.00 MXN", l)
      assert.equal(4 + 51 + 4, #l)
    end)
    it("keeps at least two spaces for long accounts", function()
      local acct = ("a"):rep(60)
      assert.equal("    " .. acct .. "  -1,000.00 USD", add.posting(acct, -1000, "USD", 51))
    end)
  end)

  describe("insert_index", function()
    local lines = { "2026-01-01 a", "    x  1", "", "2026-01-05 b", "    x  1" }
    it("goes before the first later transaction", function()
      assert.equal(4, add.insert_index(lines, "2026-01-03"))
    end)
    it("goes at the end when no later one exists", function()
      assert.equal(6, add.insert_index(lines, "2026-02-01"))
    end)
  end)

  describe("declare", function()
    it("puts a payee in sorted position", function()
      local out = add.declare({ "payee Alpha", "payee Gamma" }, "payee", "Beta")
      assert.same({ "payee Alpha", "payee Beta", "payee Gamma" }, out)
    end)
    it("puts an account after the longest common prefix", function()
      local out = add.declare(
        { "account assets:bank:b", "account expenses:food", "; end" },
        "account",
        "assets:bank:new"
      )
      assert.same({ "account assets:bank:b", "account assets:bank:new", "account expenses:food", "; end" }, out)
    end)
  end)

  describe("target_file", function()
    it("uses the add.file function", function()
      config.setup({ journal = "/j/all.journal", add = { file = function(d) return "/j/" .. d:sub(1, 4) .. ".journal" end } })
      assert.equal("/j/2026.journal", add.target_file("2026-12-08"))
    end)
    it("defaults to the journal", function()
      config.setup({ journal = "/j/all.journal" })
      assert.equal("/j/all.journal", add.target_file("2026-12-08"))
    end)
  end)

  describe("last_accounts", function()
    it("returns first and last posting accounts of the last transaction with the payee", function()
      local lines = {
        "2026-01-01 Oxxo | snack",
        "    expenses:food  1 MXN",
        "    assets:cash",
        "",
        "2026-01-02 Oxxo  ; tag:x",
        "    expenses:junk  1 MXN",
        "    liabilities:card",
      }
      local to, from = add.last_accounts({ lines }, "Oxxo")
      assert.equal("expenses:junk", to)
      assert.equal("liabilities:card", from)
    end)
  end)
end)

describe("add.run", function()
  local tmp, ui_input, ui_select, notify, msgs

  before_each(function()
    tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
    vim.fn.writefile({ "2026-01-01 Old", "    a  1 MXN", "    b" }, tmp .. "/main.journal")
    vim.fn.writefile({ "payee Old" }, tmp .. "/payees.journal")
    ui_input, ui_select, notify, msgs = vim.ui.input, vim.ui.select, vim.notify, {}
    vim.notify = function(m)
      msgs[#msgs + 1] = m
    end
  end)

  after_each(function()
    vim.ui.input, vim.ui.select, vim.notify = ui_input, ui_select, notify
    vim.fn.delete(tmp, "rf")
  end)

  it("does not declare anything when the target file is missing", function()
    config.setup({
      journal = tmp .. "/main.journal",
      commodity = "MXN",
      add = { payees_file = tmp .. "/payees.journal", file = function(d) return tmp .. "/" .. d:sub(1, 4) .. ".journal" end },
    })
    local answers = { "2027-01-02", "New Payee", "", "5", "" }
    local picks = { "+ New…", "a", "b" }
    vim.ui.input = function(_, cb)
      cb(table.remove(answers, 1))
    end
    vim.ui.select = function(_, _, cb)
      cb(table.remove(picks, 1))
    end
    add.run()
    vim.wait(5000, function()
      return #msgs > 0
    end)
    assert.truthy(msgs[1]:match("2027%.journal not found"))
    assert.same({ "payee Old" }, vim.fn.readfile(tmp .. "/payees.journal"))
  end)
end)

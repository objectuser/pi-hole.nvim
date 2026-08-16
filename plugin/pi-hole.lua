if vim.g.loaded_pi_hole_nvim then
  return
end
vim.g.loaded_pi_hole_nvim = true

require("pi-hole")

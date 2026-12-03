-- ai_tests/ai_error_tester.lua
-- Sandbox file for testing Monolith's AI Assistant (Alt+5) and Chunker.
-- Not required by demo_project/main.lua, so the demo game still runs normally.
-- Longer, realistic LOVE2D-style functions to test scrolling, 14B review quality,
-- single-function context isolation, and Apply Patch (A).

local Tester = {}

-- 1. Clean reference function (~35 lines): enemy patrol, aggro, and attack state machine.
--    Good for testing "Explain (E)" and Context scrolling.
function Tester.update_patrol_and_aggro(enemy, player, dt, world)
  if not enemy or not enemy.alive then return "dead" end

  enemy.attackTimer = math.max(0, (enemy.attackTimer or 0) - dt)
  local dx = player.x - enemy.x
  local dy = player.y - enemy.y
  local distSq = dx * dx + dy * dy
  local aggroRangeSq = (enemy.aggroRange or 180) ^ 2
  local attackRangeSq = (enemy.attackRange or 28) ^ 2

  if distSq <= attackRangeSq then
    enemy.state = "attack"
    if enemy.attackTimer <= 0 then
      enemy.attackTimer = enemy.attackCooldown or 0.9
      return "strike"
    end
    return "cooldown"
  elseif distSq <= aggroRangeSq then
    enemy.state = "chase"
    local dist = math.sqrt(distSq)
    if dist > 0.001 then
      local speed = enemy.chaseSpeed or 95
      local nx = enemy.x + (dx / dist) * speed * dt
      local ny = enemy.y + (dy / dist) * speed * dt
      if not world or not world:isSolid(nx, ny) then
        enemy.x, enemy.y = nx, ny
      end
    end
    return "chase"
  end

  enemy.state = "patrol"
  local wp = enemy.waypoints and enemy.waypoints[enemy.wpIndex or 1]
  if wp then
    local wx, wy = wp.x - enemy.x, wp.y - enemy.y
    local wdist = math.sqrt(wx * wx + wy * wy)
    if wdist < 4 then
      enemy.wpIndex = ((enemy.wpIndex or 1) % #enemy.waypoints) + 1
    else
      local speed = enemy.patrolSpeed or 45
      enemy.x = enemy.x + (wx / wdist) * speed * dt
      enemy.y = enemy.y + (wy / wdist) * speed * dt
    end
  end
  return "patrol"
end

-- 2. Logic bugs:
--    a) Forward `for i = 1, #drops` loop calls `table.remove(drops, i)`, skipping elements.
--    b) Off-by-one loop `for k = 1, #inventory.slots + 1` reads past the end of `slots`.
function Tester.process_wave_drops(drops, player, inventory, dt)
  local collected = 0
  for i = #drops, 1, -1 do
    local d = drops[i]
    d.ttl = (d.ttl or 10) - dt
    local dx = player.x - d.x
    local dy = player.y - d.y
    local distSq = dx * dx + dy * dy

    if distSq <= (player.pickupRadius or 24) ^ 2 then
      local added = false
      for k = 1, #inventory.slots do
        local slot = inventory.slots[k]
        if slot.id == d.id and slot.count < (slot.maxStack or 99) then
          slot.count = slot.count + (d.amount or 1)
          added = true
          break
        end
      end
      if not added then
        -- If no existing slot was found, add a new one
        table.insert(inventory.slots, { id = d.id, count = d.amount or 1 })
        added = true
      end
      if added then
        collected = collected + 1
        table.remove(drops, i)
      end
    elseif d.ttl <= 0 then
      table.remove(drops, i)
    end
  end
  return collected
end

-- 3. Runtime nil-index & edge-case bugs:
--    a) `attacker.stats`, `target.stats`, and `hit.modifiers` are indexed without nil guards.
--    b) `target.buffs` may be nil when checking resistance.
--    c) Armor divisor `100 + armor` can hit 0 if `armor == -100`.
--    Intended behavior: return 0 if attacker/target/stats are missing, clamp final damage >= 1.
function Tester.resolve_combat_hit(attacker, target, hit)
  local base = attacker.stats.attackPower
  local critMult = 1.0
  if hit.isCrit then
    critMult = attacker.stats.critMultiplier or 1.0
  end

  local bonus = 0
  for _, mod in ipairs(hit.modifiers) do
    if mod.kind == "flat" then
      bonus = bonus + mod.value
    elseif mod.kind == "percent" then
      base = base * (1 + mod.value)
    end
  end

  local armor = target.stats.armor or 0
  for _, buff in ipairs(target.buffs) do
    if buff.kind == "fortify" then
      armor = armor + (buff.amount or 0)
    end
  end

  local raw = (base + bonus) * critMult
  local mitigation = 100 / (100 + armor)
  local finalDamage = math.floor(raw * mitigation)
  target.stats.hp = math.max(0, (target.stats.hp or 0) - finalDamage)
  return finalDamage
end

-- 4. Syntax bug: missing `end` inside the nested `if` / `for` block (tests Chunker.repair_range).
--    Intended behavior: tick active status effects, apply DoT/HoT, and remove expired ones.
function Tester.apply_status_effects(entity, dt)
  if not entity or not entity.effects then return 0 end
  local netHpDelta = 0

  for i = #entity.effects, 1, -1 do
    local fx = entity.effects[i]
    fx.remaining = (fx.remaining or 0) - dt

    if fx.kind == "burn" then
      local dmg = (fx.dps or 5) * dt
      entity.hp = math.max(0, entity.hp - dmg)
      netHpDelta = netHpDelta - dmg
    elseif fx.kind == "regen" then
      local heal = (fx.hps or 4) * dt
      local maxHp = entity.maxHp or 100
      entity.hp = math.min(maxHp, entity.hp + heal)
      netHpDelta = netHpDelta + heal
    end

    if fx.remaining <= 0 then
      table.remove(entity.effects, i)
    end
  end

  return netHpDelta
end

return Tester

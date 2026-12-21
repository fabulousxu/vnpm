'use strict'

const { membership } = require('../../membership.cjs')
const { receive } = require('../../receive.cjs')

const team = module.exports
team.create = (name, opts = {}) =>
  Promise.resolve().then(() => receive(membership('team.create', [name, opts])))

team.destroy = async (name, opts = {}) => {
  await receive(membership('team.destroy', [name, opts]))
  return true
}

team.add = (user, name, opts = {}) => receive(membership('team.add', [user, name, opts]))

team.rm = async (user, name, opts = {}) => {
  await receive(membership('team.rm', [user, name, opts]))
  return true
}

team.lsTeams = (...args) => team.lsTeams.stream(...args).collect()
team.lsTeams.stream = (name, opts = {}) => receive(membership('team.lsTeams', [name, opts]))

team.lsUsers = (...args) => team.lsUsers.stream(...args).collect()
team.lsUsers.stream = (name, opts = {}) => receive(membership('team.lsUsers', [name, opts]))

team.edit = () => membership('team.edit', [])

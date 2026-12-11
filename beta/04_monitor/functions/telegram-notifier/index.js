'use strict';

const functions = require('@google-cloud/functions-framework');
const { createNotifier } = require('./notifier');

functions.http('notifyTelegram', createNotifier({
  projectId: process.env.GOOGLE_PROJECT_ID,
  projectName: process.env.PROJECT_NAME,
  mainAppPolicyName: process.env.MONITORING_MAIN_APP_POLICY_NAME,
  chatId: process.env.TELEGRAM_CHAT_ID,
  token: process.env.TELEGRAM_BOT_TOKEN,
}));

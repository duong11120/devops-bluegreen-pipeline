const form = document.getElementById('login')
const message = document.getElementById('loginMessage')
const logout = document.getElementById('logout')
const rollback = document.getElementById('rollback')
const rollText = document.getElementById('rollText')
const discardold = document.getElementById('discardold')
const discardText = document.getElementById('discardText')
const resetDatabase = document.getElementById('resetDatabase')
const resetText = document.getElementById('resetText')
const statusList = document.getElementById('statusList')
const statusText = document.getElementById('statusText')
const blocklistText = document.getElementById('blocklistText')
const whitelistText = document.getElementById('whitelistText')
const listType = document.getElementById('listType')
const submitIP = document.getElementById('submitIP')
const submitStatus = document.getElementById('submitStatus')

const basePath = window.location.pathname.startsWith('/admin') ? '/admin' : ''

if (form) {
  form.addEventListener('submit', async (event) => {
    event.preventDefault()
    message.textContent = ''
    callLogin();
  })
}

if (logout) {
  logout.addEventListener('click', callLogout);
}

if (rollback) {
  rollback.addEventListener('click', callRollback);
}

if (discardold) {
  discardold.addEventListener('click', callDiscardOld);
}

if (resetDatabase) {
  resetDatabase.addEventListener('click', callResetDatabase);
}

if (submitIP) {
  submitIP.addEventListener('click', async (event) => {
    if (!listType) {
      return;
    }
    if (listType.value == 'whitelist') {
      callPostWhitelist();
    } else if (listType.value == 'blocklist') {
      callPostBlocklist();
    }
  })
}

if (statusList) {
  setInterval(async () => {
    callContainerStatus();
    callGetBlocked();
    callGetWhitelist();
}, 10000)
}

async function callLogin() {
  try {
      const response = await fetch(`${basePath}/login`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'same-origin',
        body: JSON.stringify({
          username: document.getElementById('username').value,
          password: document.getElementById('password').value
        })
      })

      if (!response.ok) {
        message.textContent = response.status === 401
          ? 'Incorrect username or password.'
          : 'Login failed. Please try again.'
        return
      }

      window.location.assign(`${basePath}/panel`)
    } catch {
      message.textContent = 'Could not reach the server.'
    }
}

function callLogout() {
  fetch(`${basePath}/logout`, {
    method: 'POST',
    credentials: 'same-origin'
  }).then(() => {
    window.location.assign(`${basePath}/`)
  }).catch(() => {
    window.location.assign(`${basePath}/`)
  })
}

async function callContainerStatus() {
  try {
      const response = await fetch(`${basePath}/container_status`, {
        method: 'GET',
        credentials: 'same-origin'
      })

      if (!response.ok) {
        statusText.textContent = "Could not get container status";
        return;
      }

      const data = await response.json()
      const dataStatus = data.containers;

      statusList.innerHTML = '';

      for (var i = 0; i < dataStatus.length; i++) {
        const newItem = document.createElement('li');
        newItem.textContent = `Name: ${dataStatus[i].name} CPU: ${dataStatus[i].cpu} Memory: ${dataStatus[i].memory} Uptime: ${dataStatus[i].uptime} StartedAt: ${dataStatus[i].startedAt}`;
        statusList.appendChild(newItem);
      }
      statusText.textContent = '';

  } catch {
      statusText.textContent = "Could not get container status";
  }
}

async function callGetBlocked() {
  try {
      const response = await fetch(`${basePath}/BLOCKED`, {
        method: 'GET',
        credentials: 'same-origin'
      })

      if (!response.ok) {
        blocklistText.textContent = "Could not get blocklist";
        return;
      }

      blocklistText.textContent = await response.text();

  } catch {
      blocklistText.textContent = "Could not get blocklist";
  }
}

async function callGetWhitelist() {
  try {
      const response = await fetch(`${basePath}/WHITELIST`, {
        method: 'GET',
        credentials: 'same-origin'
      })

      if (!response.ok) {
        whitelistText.textContent = "Could not get whitelist";
        return;
      }

      whitelistText.textContent = await response.text();

  } catch {
      whitelistText.textContent = "Could not get whitelist";
  }
}

async function callPostBlocklist() {
  try {
      const response = await fetch(`${basePath}/BLOCK`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'same-origin',
        body: JSON.stringify({
          ip: document.getElementById('ip').value
        })
      })

      if (!response.ok) {
        submitStatus.textContent = 'Submit failed'
        return;
      }

      submitStatus.textContent = 'Submit succeeded'
      
    } catch {
      submitStatus.textContent = 'Submit failed'
    }
}

async function callPostWhitelist() {
  try {
      const response = await fetch(`${basePath}/WHITELIST`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'same-origin',
        body: JSON.stringify({
          ip: document.getElementById('ip').value
        })
      })

      if (!response.ok) {
        submitStatus.textContent = 'Submit failed'
        return;
      }

      submitStatus.textContent = 'Submit succeeded'
      
    } catch {
      submitStatus.textContent = 'Submit failed'
    }
}

async function callResetDatabase() {
  try {
      const response = await fetch(`${basePath}/RESET_BLOCKLIST`, {
        method: 'POST',
        credentials: 'same-origin'
      })

      if (!response.ok) {
        resetText.textContent = "Could not reset database";
        return;
      }

      resetText.textContent = "Database reset";

  } catch {
      resetText.textContent = "Could not reset database";
  }
}

async function callRollback() {
  try {
      const response = await fetch(`${basePath}/ROLLBACK`, {
        method: 'POST',
        credentials: 'same-origin'
      })

      if (!response.ok) {
        rollText.textContent = "Could not rollback";
        return;
      }

      rollText.textContent = "Rollbacked";

  } catch {
      rollText.textContent = "Could not rollback";
  }
}

async function callDiscardOld() {
  try {
      const response = await fetch(`${basePath}/DISCARDOLD`, {
        method: 'POST',
        credentials: 'same-origin'
      })

      if (!response.ok) {
        discardText.textContent = "Could not discard old";
        return;
      }

      discardText.textContent = "Old discarded";

  } catch {
      discardText.textContent = "Could not discard old";
  }
}
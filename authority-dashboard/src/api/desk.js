// The desk on autopilot: what Saarthi handled today, what needs a person, and its recent decisions.
import axios from './axios';

export const deskAPI = {
  async view(limit = 40) {
    const { data } = await axios.get('/dashboard/desk', { params: { limit } });
    return data;
  },
};
